pub mod ffi;
pub mod host_ops;
pub mod protocol;

pub use ffi::{
    HostCallbackV1, HostCallbackV2, HostClient, HostFreeFn, PluginEntryFn, PluginFreeFn,
    alloc_c_string, dispatch_plugin_call, free_c_string, register_host_v1, register_host_v2,
};
pub use host_ops::{Capability, HostOp, HostRequest};
pub use protocol::{
    DescribeReply, PluginErrorReply, PluginRequest, ToolSpec, TurnReply, TurnResult,
};

pub const ABI_VERSION: u32 = 1;

pub trait Plugin: Send + Sync {
    fn describe(&self, friday_version: u32) -> DescribeReply;

    fn call(&self, tool: &str, arguments: serde_json::Value, spoken: bool) -> serde_json::Value;

    fn tick(&self) -> serde_json::Value {
        serde_json::json!({})
    }

    fn load(&self, _lease: &str) -> serde_json::Value {
        serde_json::json!({})
    }

    fn stop(&self, _reason: &str) -> serde_json::Value {
        serde_json::json!({})
    }

    fn unload(&self) -> serde_json::Value {
        serde_json::json!({})
    }

    fn turn(&self, _arguments: &[String], _folder: &str) -> serde_json::Value {
        serde_json::json!({ "error": "This extension does not support turn." })
    }

    fn event(&self, _name: &str, _payload: serde_json::Value) -> serde_json::Value {
        serde_json::json!({})
    }
}
