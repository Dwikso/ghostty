//! (Fork) Minimal hand-written WebKitGTK 6.0 bindings for the
//! `link-webview` feature. zig-gobject doesn't ship WebKit bindings, so we
//! declare only the handful of C functions we need.
const std = @import("std");
const gtk = @import("gtk");

const log = std.log.scoped(.gtk_webkit);

pub const WebView = opaque {};
const PolicyDecision = opaque {};
const NavigationAction = opaque {};
const URIRequest = opaque {};

extern fn webkit_web_view_new() *gtk.Widget;
extern fn webkit_web_view_load_uri(view: *WebView, uri: [*:0]const u8) void;
extern fn webkit_navigation_policy_decision_get_navigation_action(d: *PolicyDecision) ?*NavigationAction;
extern fn webkit_navigation_action_get_request(a: *NavigationAction) ?*URIRequest;
extern fn webkit_uri_request_get_uri(r: *URIRequest) ?[*:0]const u8;
extern fn webkit_policy_decision_ignore(d: *PolicyDecision) void;
extern fn webkit_navigation_action_is_user_gesture(a: *NavigationAction) c_int;
extern fn g_signal_connect_data(
    instance: *anyopaque,
    signal: [*:0]const u8,
    handler: *const anyopaque,
    data: ?*anyopaque,
    destroy: ?*const anyopaque,
    flags: c_uint,
) c_ulong;

/// WebKitPolicyDecisionType
const decision_navigation_action: c_int = 0;
const decision_new_window_action: c_int = 1;

/// Create a new web view widget that refuses navigation to anything but
/// web schemes (no `file://`, no custom handlers) and never opens popups.
pub fn newWebView() *gtk.Widget {
    const widget = webkit_web_view_new();
    _ = g_signal_connect_data(
        widget,
        "decide-policy",
        @ptrCast(&decidePolicy),
        null,
        null,
        0,
    );
    return widget;
}

pub fn loadUri(widget: *gtk.Widget, uri: [:0]const u8) void {
    webkit_web_view_load_uri(@ptrCast(widget), uri.ptr);
}

fn decidePolicy(
    view: *WebView,
    decision: *PolicyDecision,
    kind: c_int,
    _: ?*anyopaque,
) callconv(.c) c_int {
    switch (kind) {
        // No popups. A link the user clicked with target=_blank opens in
        // this same view instead; script-initiated popups are dropped.
        decision_new_window_action => {
            webkit_policy_decision_ignore(decision);
            const action = webkit_navigation_policy_decision_get_navigation_action(decision) orelse return 1;
            if (webkit_navigation_action_is_user_gesture(action) == 0) return 1;
            const request = webkit_navigation_action_get_request(action) orelse return 1;
            const uri = webkit_uri_request_get_uri(request) orelse return 1;
            if (isWebUrl(std.mem.span(uri))) webkit_web_view_load_uri(view, uri);
            return 1;
        },

        decision_navigation_action => {
            const action = webkit_navigation_policy_decision_get_navigation_action(decision) orelse return 0;
            const request = webkit_navigation_action_get_request(action) orelse return 0;
            const uri = webkit_uri_request_get_uri(request) orelse return 0;
            if (!isAllowedNavigation(std.mem.span(uri))) {
                log.warn("link-webview: blocked navigation to {s}", .{uri});
                webkit_policy_decision_ignore(decision);
                return 1;
            }
            return 0;
        },

        // Responses: default handling.
        else => return 0,
    }
}

/// True if `url` is an absolute http(s) URL with a host. This is the only
/// kind of URL we ever open in the web view on a click.
pub fn isWebUrl(url: []const u8) bool {
    const uri = std.Uri.parse(url) catch return false;
    if (!std.ascii.eqlIgnoreCase(uri.scheme, "http") and
        !std.ascii.eqlIgnoreCase(uri.scheme, "https")) return false;
    const host = uri.host orelse return false;
    return switch (host) {
        inline else => |v| v.len > 0,
    };
}

/// Navigation inside the page: web URLs, plus the schemes pages use
/// internally (about:blank, data: and blob: frames).
fn isAllowedNavigation(url: []const u8) bool {
    if (isWebUrl(url)) return true;
    const colon = std.mem.indexOfScalar(u8, url, ':') orelse return false;
    const scheme = url[0..colon];
    inline for (.{ "about", "data", "blob" }) |s| {
        if (std.ascii.eqlIgnoreCase(scheme, s)) return true;
    }
    return false;
}

test isWebUrl {
    const testing = std.testing;
    try testing.expect(isWebUrl("http://localhost:5173"));
    try testing.expect(isWebUrl("https://example.com/a?b=c#d"));
    try testing.expect(isWebUrl("HTTPS://example.com"));
    try testing.expect(!isWebUrl("file:///etc/passwd"));
    try testing.expect(!isWebUrl("/home/user/file.txt"));
    try testing.expect(!isWebUrl("ftp://example.com"));
    try testing.expect(!isWebUrl("javascript:alert(1)"));
    try testing.expect(!isWebUrl("http://"));
    try testing.expect(!isWebUrl("src/main.zig"));
}

test isAllowedNavigation {
    const testing = std.testing;
    try testing.expect(isAllowedNavigation("https://example.com"));
    try testing.expect(isAllowedNavigation("about:blank"));
    try testing.expect(isAllowedNavigation("blob:https://example.com/x"));
    try testing.expect(!isAllowedNavigation("file:///etc/passwd"));
    try testing.expect(!isAllowedNavigation("mailto:a@b.c"));
}
