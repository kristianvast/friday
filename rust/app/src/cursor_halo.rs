use std::sync::{Mutex, PoisonError};
use std::time::{Duration, Instant};

use friday_core::input_tools::PointerSample;
use friday_core::log::Log;
use serde::Serialize;
use tauri::{AppHandle, Emitter, Listener, Manager, WebviewWindow};

use crate::writer_overlay::{configure_floating, ensure_window};

pub(crate) const LABEL: &str = "cursor-halo";
const SIZE: f64 = 240.0;
const IDLE: Duration = Duration::from_millis(1100);

#[derive(Default)]
struct Halo {
    ready: bool,
    pending: Vec<(Frame, Instant)>,
    generation: u64,
}

#[derive(Clone, Serialize)]
struct Frame {
    x: f64,
    y: f64,
    scale: f64,
    click: bool,
    age: f64,
}

pub(crate) fn init(app: &AppHandle) {
    app.manage(Mutex::new(Halo::default()));
    let handle = app.clone();
    app.listen("cursor-halo-ready", move |_| {
        let app = handle.clone();
        let _scheduled = handle.run_on_main_thread(move || {
            let state = app.state::<Mutex<Halo>>();
            let mut halo = state.lock().unwrap_or_else(PoisonError::into_inner);
            halo.ready = true;
            if let Some(window) = app.get_webview_window(LABEL) {
                let frames: Vec<_> = halo
                    .pending
                    .drain(..)
                    .filter(|(_, stamp)| stamp.elapsed() < IDLE)
                    .map(|(mut frame, stamp)| {
                        frame.age = stamp.elapsed().as_secs_f64() * 1000.0;
                        frame
                    })
                    .collect();
                if !frames.is_empty() {
                    show(&window, frames);
                }
            }
        });
    });
}

pub(crate) fn sample(app: &AppHandle, sample: PointerSample) {
    let handle = app.clone();
    let stamp = Instant::now();
    let _scheduled = app.run_on_main_thread(move || {
        if let Err(err) = update(&handle, &sample, stamp) {
            Log::write(&format!("cursor halo: {err}"));
        }
    });
}

fn update(app: &AppHandle, sample: &PointerSample, stamp: Instant) -> tauri::Result<()> {
    let window = ensure_window(app, LABEL, "index.html?view=cursor-halo", SIZE, SIZE)?;
    let (x, y) = sample.point;
    let mut origin = (x, y);
    let mut scale = 1.0;
    #[cfg(target_os = "linux")]
    {
        use gtk::prelude::WidgetExt;
        use gtk_layer_shell::LayerShell;
        let gtk = window.gtk_window()?;
        if gtk_layer_shell::is_supported() {
            let b = sample.bounds;
            #[expect(
                clippy::cast_possible_truncation,
                reason = "GDK desktop coordinates fit in i32"
            )]
            if let Some(output) = gtk.display().monitor_at_point(
                b.x.midpoint(b.x + b.width) as i32,
                b.y.midpoint(b.y + b.height) as i32,
            ) {
                if gtk.monitor().as_ref() != Some(&output) {
                    gtk.set_monitor(&output);
                }
                gtk.set_exclusive_zone(-1);
                let geometry = gtk::gdk::prelude::MonitorExt::geometry(&output);
                origin = (x - f64::from(geometry.x()), y - f64::from(geometry.y()));
            }
        }
    }
    #[cfg(not(target_os = "linux"))]
    {
        if let Some(monitor) = window.monitor_from_point(x, y)? {
            scale = monitor.scale_factor();
        }
    }
    #[cfg(target_os = "linux")]
    let _ = &mut scale;
    #[cfg(not(target_os = "linux"))]
    let _ = (&mut origin, sample.bounds);
    let radius = SIZE / 2.0 * scale;
    configure_floating(
        &window,
        origin.0 - radius,
        origin.1 - radius,
        SIZE,
        SIZE,
        false,
        false,
    );

    let state = app.state::<Mutex<Halo>>();
    let mut halo = state.lock().unwrap_or_else(PoisonError::into_inner);
    halo.generation += 1;
    let generation = halo.generation;
    let frame = Frame {
        x,
        y,
        scale,
        click: sample.click,
        age: stamp.elapsed().as_secs_f64() * 1000.0,
    };
    if halo.ready {
        show(&window, vec![frame]);
    } else {
        halo.pending.retain(|(_, at)| at.elapsed() < IDLE);
        halo.pending.push((frame, stamp));
    }
    let handle = app.clone();
    tauri::async_runtime::spawn(async move {
        tokio::time::sleep(IDLE.saturating_sub(stamp.elapsed())).await;
        let app = handle.clone();
        let _scheduled = handle.run_on_main_thread(move || {
            let state = app.state::<Mutex<Halo>>();
            let halo = state.lock().unwrap_or_else(PoisonError::into_inner);
            if halo.generation == generation {
                let _hidden = window.hide();
            }
        });
    });
    Ok(())
}

fn show(window: &WebviewWindow, frames: Vec<Frame>) {
    let _sent = window.emit_to(LABEL, "cursor-halo-samples", frames);
    if !window.is_visible().unwrap_or(false) {
        let _shown = window.show();
    }
}
