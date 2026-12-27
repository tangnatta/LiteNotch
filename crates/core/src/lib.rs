//! Platform-independent logic for LiteNotch.
//!
//! Nothing here reads a clock, touches the filesystem, or spawns a thread:
//! callers pass `now_ms` (Unix milliseconds) in and act on the returned
//! effects. [`state::Core`] ties the feature modules together.
#![forbid(unsafe_code)]

pub mod agent;
pub mod analytics;
pub mod body;
pub mod caffeine;
pub mod calendar;
pub mod clipboard;
pub mod countdown;
pub mod day;
pub mod eq;
pub mod home;
pub mod ipc;
pub mod lyrics;
pub mod media;
pub mod meeting;
pub mod notify;
pub mod pomodoro;
pub mod schema;
pub mod state;
pub mod update;
pub mod usage;
pub mod wellness;
