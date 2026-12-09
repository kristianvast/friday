use std::{
    num::NonZeroU32,
    sync::{
        Arc, Mutex,
        atomic::{AtomicBool, Ordering},
        mpsc,
    },
    thread::{self, JoinHandle},
    time::{Duration, Instant},
};

use cpal::traits::{DeviceTrait, HostTrait, StreamTrait};

use crate::{
    CAPTURE_RATE, CaptureFrame, EchoCanceller, EchoError, PLAYBACK_RATE,
    timeline::{Reference, Stamp},
};

mod callbacks;

const QUEUED: usize = 96_000;
const TIMEOUT: Duration = Duration::from_secs(3);

#[derive(Debug, thiserror::Error)]
pub enum AudioError {
    #[error("no default {0} endpoint")]
    Missing(&'static str),
    #[error("default endpoints did not match the requested device IDs")]
    EndpointMismatch,
    #[error("unsupported audio format {0}")]
    Format(cpal::SampleFormat),
    #[error("invalid stream configuration with zero sample rate or channels")]
    Config,
    #[error("audio stream: {0}")]
    Stream(#[from] cpal::Error),
    #[error("audio worker: {0}")]
    Worker(#[from] std::io::Error),
    #[error(transparent)]
    Echo(#[from] EchoError),
    #[error("audio worker has stopped")]
    WorkerStopped,
}

#[derive(Debug)]
pub struct DevicePair {
    input: cpal::Device,
    output: cpal::Device,
    loopback: bool,
}

impl DevicePair {
    pub fn defaults() -> Result<Self, AudioError> {
        #[cfg(target_os = "linux")]
        let host =
            cpal::host_from_id(cpal::HostId::PulseAudio).unwrap_or_else(|_| cpal::default_host());
        #[cfg(not(target_os = "linux"))]
        let host = cpal::default_host();
        let input = host
            .default_input_device()
            .ok_or(AudioError::Missing("input"))?;
        let output = host
            .default_output_device()
            .ok_or(AudioError::Missing("output"))?;
        Ok(Self {
            input,
            output,
            loopback: false,
        })
    }

    #[cfg(target_os = "windows")]
    pub fn default_loopback() -> Result<Self, AudioError> {
        let host = cpal::default_host();
        let input = host
            .default_output_device()
            .ok_or(AudioError::Missing("output"))?;
        let output = host
            .default_output_device()
            .ok_or(AudioError::Missing("output"))?;
        Ok(Self {
            input,
            output,
            loopback: true,
        })
    }

    pub fn require_ids(self, input: &str, output: &str) -> Result<Self, AudioError> {
        if self.input.id()?.to_string() == input && self.output.id()?.to_string() == output {
            Ok(self)
        } else {
            Err(AudioError::EndpointMismatch)
        }
    }
}

pub struct Audio {
    streams: Option<(cpal::Stream, cpal::Stream)>,
    playback: mpsc::SyncSender<f32>,
    flush: Arc<AtomicBool>,
    frames: mpsc::Receiver<Captured>,
    errors: mpsc::Receiver<AudioError>,
    worker: Option<JoinHandle<()>>,
}

#[derive(Debug)]
pub struct Captured {
    pub microphone: CaptureFrame,
    pub cleaned: CaptureFrame,
}

impl std::fmt::Debug for Audio {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        f.debug_struct("Audio").finish_non_exhaustive()
    }
}

impl Audio {
    pub fn open(devices: &DevicePair) -> Result<Self, AudioError> {
        let input = if devices.loopback {
            devices.input.default_output_config()?
        } else {
            devices.input.default_input_config()?
        };
        let output = devices.output.default_output_config()?;
        let epoch = Instant::now();
        let reference = Arc::new(Mutex::new(Reference::new()));
        let (playback, speaker) = mpsc::sync_channel(QUEUED);
        let (microphone, recorded) = mpsc::sync_channel(100);
        let (cleaned, frames) = mpsc::sync_channel(100);
        let (failure, errors) = mpsc::sync_channel(1);
        let flush = Arc::new(AtomicBool::new(false));
        let output_stream = callbacks::output(
            &devices.output,
            output,
            callbacks::Speaker::new(epoch, Arc::clone(&reference), speaker, Arc::clone(&flush)),
            failure.clone(),
        )?;
        let input_stream = callbacks::input(
            &devices.input,
            input,
            callbacks::Microphone::new(epoch, microphone),
            failure.clone(),
        )?;
        let (ready, initialized) = mpsc::channel();
        let worker = thread::Builder::new()
            .name("friday-echo".into())
            .spawn(move || {
                let initialized = EchoCanceller::new();
                let mut echo = match initialized {
                    Ok(echo) => {
                        if ready.send(Ok(())).is_err() {
                            return;
                        }
                        echo
                    }
                    Err(error) => {
                        if ready.send(Err(error)).is_err() {
                            return;
                        }
                        return;
                    }
                };
                while let Ok((stamp, frame)) = recorded.recv() {
                    let paired = reference
                        .lock()
                        .unwrap_or_else(std::sync::PoisonError::into_inner)
                        .paired(stamp);
                    match echo.process(&paired, &frame) {
                        Ok(output) => callbacks::offer(
                            &cleaned,
                            Captured {
                                microphone: frame,
                                cleaned: output,
                            },
                        ),
                        Err(error) => {
                            callbacks::offer(&failure, error.into());
                            break;
                        }
                    }
                }
            })?;
        let audio = Self {
            streams: Some((input_stream, output_stream)),
            playback,
            flush,
            frames,
            errors,
            worker: Some(worker),
        };
        initialized
            .recv()
            .map_err(|_| AudioError::WorkerStopped)??;
        if let Some((input, output)) = &audio.streams {
            output.play()?;
            input.play()?;
        }
        Ok(audio)
    }

    /// Queue normalized mono 24 kHz samples. Returns how many were accepted without blocking.
    pub fn play(&self, samples: &[f32]) -> Result<usize, AudioError> {
        for (index, sample) in samples.iter().enumerate() {
            match self.playback.try_send(sample.clamp(-1.0, 1.0)) {
                Ok(()) => {}
                Err(mpsc::TrySendError::Full(_)) => return Ok(index),
                Err(mpsc::TrySendError::Disconnected(_)) => return Err(AudioError::WorkerStopped),
            }
        }
        Ok(samples.len())
    }

    /// Drop everything queued with `play` that has not reached the speaker yet.
    pub fn flush(&self) {
        self.flush.store(true, Ordering::Relaxed);
    }

    pub fn capture(&self, timeout: Duration) -> Result<Option<Captured>, AudioError> {
        if let Ok(error) = self.errors.try_recv() {
            return Err(error);
        }
        match self.frames.recv_timeout(timeout) {
            Ok(frame) => Ok(Some(frame)),
            Err(mpsc::RecvTimeoutError::Timeout) => Ok(None),
            Err(mpsc::RecvTimeoutError::Disconnected) => {
                Err(self.errors.try_recv().unwrap_or(AudioError::WorkerStopped))
            }
        }
    }
}

impl Drop for Audio {
    fn drop(&mut self) {
        drop(self.streams.take());
        if let Some(worker) = self.worker.take() {
            match worker.join() {
                Ok(()) | Err(_) => {}
            }
        }
    }
}

type TimedFrame = (Stamp, CaptureFrame);

const CAPTURE: NonZeroU32 = match NonZeroU32::new(CAPTURE_RATE) {
    Some(rate) => rate,
    None => NonZeroU32::MIN,
};
const PLAYBACK: NonZeroU32 = match NonZeroU32::new(PLAYBACK_RATE) {
    Some(rate) => rate,
    None => NonZeroU32::MIN,
};
