use std::ffi::{CStr, CString, c_char, c_void};
use std::panic::{AssertUnwindSafe, catch_unwind};
use std::sync::RwLock;

use serde_json::{Value, json};

use crate::Plugin;
use crate::protocol::PluginRequest;

pub type PluginEntryFn = unsafe extern "C" fn(*const c_char) -> *mut c_char;
pub type PluginFreeFn = unsafe extern "C" fn(*mut c_char);
pub type HostCallbackV1 = unsafe extern "C" fn(*const c_char) -> *mut c_char;
pub type HostCallbackV2 = unsafe extern "C" fn(*mut c_void, *const c_char) -> *mut c_char;
pub type HostFreeFn = unsafe extern "C" fn(*mut c_char);
pub type HostRegisterV1Fn = unsafe extern "C" fn(HostCallbackV1);
pub type HostRegisterV2Fn = unsafe extern "C" fn(*mut c_void, HostCallbackV2, HostFreeFn);

#[derive(Clone, Copy)]
enum RegisteredHost {
    V1(HostCallbackV1),
    V2 {
        ctx_addr: usize,
        callback: HostCallbackV2,
        free_reply: HostFreeFn,
    },
}

static REGISTERED_HOST: RwLock<Option<RegisteredHost>> = RwLock::new(None);

pub fn register_host_v1(callback: HostCallbackV1) {
    let mut guard = REGISTERED_HOST
        .write()
        .unwrap_or_else(std::sync::PoisonError::into_inner);
    *guard = Some(RegisteredHost::V1(callback));
}

pub fn register_host_v2(ctx: *mut c_void, callback: HostCallbackV2, free_reply: HostFreeFn) {
    let mut guard = REGISTERED_HOST
        .write()
        .unwrap_or_else(std::sync::PoisonError::into_inner);
    *guard = Some(RegisteredHost::V2 {
        ctx_addr: ctx.addr(),
        callback,
        free_reply,
    });
}

#[derive(Debug, Clone, Copy, Default)]
pub struct HostClient;

impl HostClient {
    pub fn call_value(&self, request: &Value) -> Value {
        let Some(host) = *REGISTERED_HOST
            .read()
            .unwrap_or_else(std::sync::PoisonError::into_inner)
        else {
            return json!({ "error": "Host callback is not registered." });
        };
        let Ok(json_text) = serde_json::to_string(request) else {
            return json!({ "error": "Could not encode host request JSON." });
        };
        let Ok(c_req) = CString::new(json_text) else {
            return json!({ "error": "Host request contained an interior NUL byte." });
        };
        match host {
            RegisteredHost::V2 {
                ctx_addr,
                callback,
                free_reply,
            } => {
                let ctx = std::ptr::without_provenance_mut::<c_void>(ctx_addr);
                // SAFETY: [Category 8 — FFI] `callback` was registered by the host via
                // `friday_plugin_host_v2`, `ctx` is the exact opaque token handed over,
                // and `c_req` is a valid NUL-terminated C string for the call duration.
                let raw = unsafe { callback(ctx, c_req.as_ptr()) };
                read_and_free_host_reply(raw, Some(free_reply))
            }
            RegisteredHost::V1(callback) => {
                // SAFETY: [Category 8 — FFI] `callback` was registered by the host via
                // `friday_plugin_host` and `c_req` is a valid NUL-terminated C string.
                let raw = unsafe { callback(c_req.as_ptr()) };
                read_and_free_host_reply(raw, None)
            }
        }
    }
}

fn read_and_free_host_reply(raw: *mut c_char, free_fn: Option<HostFreeFn>) -> Value {
    if raw.is_null() {
        return json!({ "error": "Host returned null." });
    }
    // SAFETY: [Category 8 — FFI] `raw` is non-null and points to a NUL-terminated UTF-8
    // C string owned by the host until freed below.
    let bytes = unsafe { CStr::from_ptr(raw) }.to_bytes().to_vec();
    match free_fn {
        Some(free_reply) => {
            // SAFETY: [Category 12 — Free] `raw` was returned by the paired host callback
            // and `free_reply` is the host's matching deallocator; freed exactly once.
            unsafe { free_reply(raw) };
        }
        None => free_legacy_c_string(raw),
    }
    serde_json::from_slice(&bytes)
        .unwrap_or_else(|_| json!({ "error": "Host returned invalid JSON." }))
}

#[cfg(all(unix, not(miri)))]
fn free_legacy_c_string(ptr: *mut c_char) {
    // SAFETY: [Category 12 — Free] Legacy Unix v1 host allocates replies with `strdup`/`malloc`
    // in the process C heap; `ptr` is non-null and freed once here.
    unsafe { libc::free(ptr.cast::<c_void>()) };
}

#[cfg(not(all(unix, not(miri))))]
fn free_legacy_c_string(_ptr: *mut c_char) {}

pub fn alloc_c_string(text: &str) -> *mut c_char {
    let clean: String = text.chars().filter(|&ch| ch != '\0').collect();
    alloc_nul_terminated(clean.as_bytes())
}

#[cfg(all(unix, not(miri)))]
fn alloc_nul_terminated(bytes: &[u8]) -> *mut c_char {
    let Some(size) = bytes.len().checked_add(1) else {
        return std::ptr::null_mut();
    };
    // SAFETY: [Category 8 — FFI] `libc::malloc(size)` allocates `size >= 1` bytes on the
    // process C heap, matching `strdup` so both the Rust host (`friday_plugin_free`) and the
    // legacy Swift Mac host (`free`) can release the buffer cleanly.
    let buf = unsafe { libc::malloc(size) }.cast::<u8>();
    if buf.is_null() {
        return std::ptr::null_mut();
    }
    // SAFETY: [Category 10 — Bounds] `buf` points to `bytes.len() + 1` writable bytes,
    // non-overlapping with `bytes`.
    unsafe { std::ptr::copy_nonoverlapping(bytes.as_ptr(), buf, bytes.len()) };
    // SAFETY: [Category 10 — Bounds] `bytes.len()` is within the `bytes.len() + 1` allocation.
    let nul_ptr = unsafe { buf.add(bytes.len()) };
    // SAFETY: [Category 10 — Bounds] `nul_ptr` is the final byte of the `bytes.len() + 1` allocation.
    unsafe { nul_ptr.write(0) };
    buf.cast::<c_char>()
}

#[cfg(not(all(unix, not(miri))))]
fn alloc_nul_terminated(bytes: &[u8]) -> *mut c_char {
    match CString::new(bytes) {
        Ok(cstr) => cstr.into_raw(),
        Err(_) => std::ptr::null_mut(),
    }
}

/// Releases a string returned by `alloc_c_string` / `friday_plugin`.
///
/// # Safety
/// `ptr` must either be null or a pointer previously returned by `alloc_c_string`
/// from this same dynamic library that has not already been freed.
pub unsafe fn free_c_string(ptr: *mut c_char) {
    if ptr.is_null() {
        return;
    }
    #[cfg(all(unix, not(miri)))]
    {
        // SAFETY: [Category 12 — Free] Caller contract guarantees `ptr` came from
        // `alloc_nul_terminated` (`libc::malloc`) and is freed at most once.
        unsafe { libc::free(ptr.cast::<c_void>()) };
    }
    #[cfg(not(all(unix, not(miri))))]
    {
        // SAFETY: [Category 12 — Free] Caller contract guarantees `ptr` came from
        // `CString::into_raw` in this allocator and is reclaimed at most once.
        let _reclaimed = unsafe { CString::from_raw(ptr) };
    }
}

/// Dispatches one raw JSON C request into a `Plugin` implementation without unwinding across FFI.
///
/// # Safety
/// `request` must either be null or a valid, readable NUL-terminated C string for the
/// duration of this call.
pub unsafe fn dispatch_plugin_call(plugin: &dyn Plugin, request: *const c_char) -> *mut c_char {
    let outcome = catch_unwind(AssertUnwindSafe(|| {
        if request.is_null() {
            return json!({ "error": "Null request pointer." });
        }
        // SAFETY: [Category 8 — FFI] Caller contract guarantees non-null `request` points
        // to a valid NUL-terminated C string for the duration of this call.
        let raw = unsafe { CStr::from_ptr(request) }.to_bytes();
        let parsed: PluginRequest = match serde_json::from_slice(raw) {
            Ok(req) => req,
            Err(err) => return json!({ "error": format!("Invalid request JSON: {err}") }),
        };
        match parsed {
            PluginRequest::Describe { friday } => serde_json::to_value(plugin.describe(friday))
                .unwrap_or_else(|err| json!({ "error": format!("Describe encode error: {err}") })),
            PluginRequest::Call {
                tool,
                arguments,
                spoken,
            } => plugin.call(&tool, arguments, spoken),
            PluginRequest::Tick => plugin.tick(),
            PluginRequest::Load { lease } => plugin.load(&lease),
            PluginRequest::Stop { reason } => plugin.stop(&reason),
            PluginRequest::Unload => plugin.unload(),
            PluginRequest::Turn { arguments, folder } => plugin.turn(&arguments, &folder),
            PluginRequest::Event { name, payload } => plugin.event(&name, payload),
        }
    }));
    let reply = match outcome {
        Ok(value) => value,
        Err(_) => json!({ "error": "Extension panicked while handling request." }),
    };
    let encoded = serde_json::to_string(&reply)
        .unwrap_or_else(|_| r#"{"error":"Failed to serialize extension reply."}"#.to_owned());
    alloc_c_string(&encoded)
}

#[macro_export]
macro_rules! export_plugin {
    ($plugin_type:ty, $ctor:expr) => {
        static FRIDAY_PLUGIN_INSTANCE: ::std::sync::OnceLock<$plugin_type> =
            ::std::sync::OnceLock::new();

        #[unsafe(no_mangle)]
        pub unsafe extern "C" fn friday_plugin(
            request: *const ::std::ffi::c_char,
        ) -> *mut ::std::ffi::c_char {
            let instance = FRIDAY_PLUGIN_INSTANCE.get_or_init($ctor);
            // SAFETY: `request` validity is guaranteed by the C ABI contract for `friday_plugin`.
            unsafe { $crate::dispatch_plugin_call(instance, request) }
        }

        #[unsafe(no_mangle)]
        pub unsafe extern "C" fn friday_plugin_free(ptr: *mut ::std::ffi::c_char) {
            // SAFETY: `ptr` was allocated by `friday_plugin` in this library or is null.
            unsafe { $crate::free_c_string(ptr) };
        }

        #[unsafe(no_mangle)]
        pub extern "C" fn friday_plugin_host(callback: $crate::HostCallbackV1) {
            $crate::register_host_v1(callback);
        }

        #[unsafe(no_mangle)]
        pub extern "C" fn friday_plugin_host_v2(
            ctx: *mut ::std::ffi::c_void,
            callback: $crate::HostCallbackV2,
            free_reply: $crate::HostFreeFn,
        ) {
            $crate::register_host_v2(ctx, callback, free_reply);
        }
    };
}
