use std::{
    collections::VecDeque,
    num::NonZeroU32,
    sync::{
        Arc, Mutex,
        atomic::{AtomicBool, Ordering},
        mpsc,
    },
    time::Instant,
};

use cpal::{FromSample, Sample, SizedSample, SupportedStreamConfig, traits::DeviceTrait};

use super::{AudioError, CAPTURE, PLAYBACK, TIMEOUT, TimedFrame};
use crate::{
    CaptureFrame, Resampler,
    timeline::{Reference, Stamp, Timeline},
};

pub(super) fn offer<T>(sender: &mpsc::SyncSender<T>, value: T) {
    match sender.try_send(value) {
        Ok(()) | Err(mpsc::TrySendError::Full(_) | mpsc::TrySendError::Disconnected(_)) => {}
    }
}

fn report_stream_error(failure: &mpsc::SyncSender<AudioError>, error: cpal::Error) {
    if error.kind() != cpal::ErrorKind::Xrun {
        offer(failure, error.into());
    }
}

macro_rules! formats {
    ($format:expr, $build:ident, $($arg:expr),+) => {
        match $format {
            cpal::SampleFormat::F32 => $build::<f32>($($arg),+),
            cpal::SampleFormat::F64 => $build::<f64>($($arg),+),
            cpal::SampleFormat::I16 => $build::<i16>($($arg),+),
            cpal::SampleFormat::I24 => $build::<cpal::I24>($($arg),+),
            cpal::SampleFormat::I32 => $build::<i32>($($arg),+),
            cpal::SampleFormat::U16 => $build::<u16>($($arg),+),
            other => Err(AudioError::Format(other)),
        }
    };
}

pub(super) struct Microphone {
    epoch: Instant,
    send: mpsc::SyncSender<TimedFrame>,
    timeline: Timeline,
    start: Stamp,
    frame: CaptureFrame,
    filled: usize,
}

impl Microphone {
    pub(super) const fn new(epoch: Instant, send: mpsc::SyncSender<TimedFrame>) -> Self {
        Self {
            epoch,
            send,
            timeline: Timeline::new(),
            start: Stamp::ZERO,
            frame: [0.0; 160],
            filled: 0,
        }
    }

    fn samples<T: Sample>(
        &mut self,
        data: &[T],
        info: &cpal::InputCallbackInfo,
        format: &mut InputFormat,
    ) where
        f32: FromSample<T>,
    {
        let time = info.timestamp();
        let observed = Stamp::at(self.epoch, time.callback, time.capture);
        let mut stamp = self.timeline.place(observed);
        if self.filled != 0 && self.start.offset(self.filled) != stamp {
            self.filled = 0;
        }
        for sample in data
            .chunks_exact(format.channels)
            .filter_map(|frame| frame.first())
        {
            format.conversion.push(sample.to_sample(), |sample| {
                let at = self.timeline.take(&mut stamp);
                if self.filled == 0 {
                    self.start = at;
                }
                if let Some(slot) = self.frame.get_mut(self.filled) {
                    *slot = sample;
                }
                self.filled += 1;
                if self.filled == self.frame.len() {
                    offer(&self.send, (self.start, self.frame));
                    self.filled = 0;
                }
            });
        }
    }
}

struct InputFormat {
    channels: usize,
    conversion: Resampler,
}

pub(super) fn input(
    device: &cpal::Device,
    supported: SupportedStreamConfig,
    state: Microphone,
    failure: mpsc::SyncSender<AudioError>,
) -> Result<cpal::Stream, AudioError> {
    let (config, rate) = configuration(&supported)?;
    formats!(
        supported.sample_format(),
        build_input,
        device,
        config,
        (state, rate),
        failure
    )
}

fn build_input<T: SizedSample>(
    device: &cpal::Device,
    config: cpal::StreamConfig,
    source: (Microphone, NonZeroU32),
    failure: mpsc::SyncSender<AudioError>,
) -> Result<cpal::Stream, AudioError>
where
    f32: FromSample<T>,
{
    let (mut state, rate) = source;
    let mut format = InputFormat {
        channels: usize::from(config.channels),
        conversion: Resampler::new(rate, CAPTURE),
    };
    Ok(device.build_input_stream(
        config,
        move |data: &[T], info| state.samples(data, info, &mut format),
        move |error| report_stream_error(&failure, error),
        Some(TIMEOUT),
    )?)
}

pub(super) struct Speaker {
    epoch: Instant,
    timeline: Timeline,
    reference: Arc<Mutex<Reference>>,
    samples: mpsc::Receiver<f32>,
    flush: Arc<AtomicBool>,
}

impl Speaker {
    pub(super) const fn new(
        epoch: Instant,
        reference: Arc<Mutex<Reference>>,
        samples: mpsc::Receiver<f32>,
        flush: Arc<AtomicBool>,
    ) -> Self {
        Self {
            epoch,
            reference,
            samples,
            flush,
            timeline: Timeline::new(),
        }
    }

    fn render<T: Sample + FromSample<f32>>(
        &mut self,
        buffer: &mut [T],
        info: &cpal::OutputCallbackInfo,
        format: &mut OutputFormat,
    ) {
        if self.flush.swap(false, Ordering::Relaxed) {
            while self.samples.try_recv().is_ok() {}
            format.buffer.clear();
        }
        let time = info.timestamp();
        let mut stamp = self
            .timeline
            .place(Stamp::at(self.epoch, time.callback, time.playback));
        let mut reference = self
            .reference
            .lock()
            .unwrap_or_else(std::sync::PoisonError::into_inner);
        for frame in buffer.chunks_exact_mut(format.channels) {
            while format.buffer.is_empty() {
                let input = self.samples.try_recv().unwrap_or(0.0);
                format
                    .playback
                    .push(input, |converted| format.buffer.push_back(converted));
            }
            let sample = format.buffer.pop_front().unwrap_or(0.0);
            let delivered = T::from_sample(sample);
            frame.fill(delivered);
            format.reference.push(sample, |sample| {
                reference.insert(self.timeline.take(&mut stamp), sample);
            });
        }
    }
}

struct OutputFormat {
    channels: usize,
    playback: Resampler,
    reference: Resampler,
    buffer: VecDeque<f32>,
}

pub(super) fn output(
    device: &cpal::Device,
    supported: SupportedStreamConfig,
    state: Speaker,
    failure: mpsc::SyncSender<AudioError>,
) -> Result<cpal::Stream, AudioError> {
    let (config, rate) = configuration(&supported)?;
    formats!(
        supported.sample_format(),
        build_output,
        device,
        config,
        (state, rate),
        failure
    )
}

fn build_output<T: SizedSample + FromSample<f32>>(
    device: &cpal::Device,
    config: cpal::StreamConfig,
    sink: (Speaker, NonZeroU32),
    failure: mpsc::SyncSender<AudioError>,
) -> Result<cpal::Stream, AudioError> {
    let (mut state, rate) = sink;
    let max =
        usize::try_from(rate.get().div_ceil(PLAYBACK.get())).map_err(|_| AudioError::Config)?;
    let mut format = OutputFormat {
        channels: usize::from(config.channels),
        playback: Resampler::new(PLAYBACK, rate),
        reference: Resampler::new(rate, CAPTURE),
        buffer: VecDeque::with_capacity(max),
    };
    Ok(device.build_output_stream(
        config,
        move |data: &mut [T], info| state.render(data, info, &mut format),
        move |error| report_stream_error(&failure, error),
        Some(TIMEOUT),
    )?)
}

fn configuration(
    supported: &SupportedStreamConfig,
) -> Result<(cpal::StreamConfig, NonZeroU32), AudioError> {
    let config = supported.config();
    let rate = NonZeroU32::new(config.sample_rate)
        .filter(|_| config.channels != 0)
        .ok_or(AudioError::Config)?;
    Ok((config, rate))
}
