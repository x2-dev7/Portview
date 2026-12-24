use crate::devices::tool;
use std::io::{BufRead, BufReader};
use std::process::{Child, ChildStderr, Stdio};
use std::thread::{self, JoinHandle};

#[derive(Clone, Copy, PartialEq, Debug)]
pub enum Mode {
    Auto,
    FullHd60,
    FullHd30,
    Hd60,
}

impl Mode {
    pub fn label(self) -> &'static str {
        match self {
            Self::Auto => "Device default",
            Self::FullHd60 => "1080p · 60 fps",
            Self::FullHd30 => "1080p · 30 fps",
            Self::Hd60 => "720p · 60 fps",
        }
    }
}

fn capture_args(windows: bool, video: &str, audio: Option<&str>, mode: Mode) -> Vec<String> {
    let mut args = vec![
        "-nostdin",
        "-hide_banner",
        "-loglevel",
        "error",
        "-f",
        if windows { "dshow" } else { "v4l2" },
        "-thread_queue_size",
        "4",
    ];
    if mode != Mode::Auto {
        let size = if mode == Mode::Hd60 {
            "1280x720"
        } else {
            "1920x1080"
        };
        let fps = if mode == Mode::FullHd30 { "30" } else { "60" };
        args.extend(["-video_size", size, "-framerate", fps]);
    }
    let source = if windows {
        match audio {
            Some(mic) => format!("video={video}:audio={mic}"),
            None => format!("video={video}"),
        }
    } else {
        video.to_owned()
    };
    args.extend(["-i", &source]);
    if let (false, Some(mic)) = (windows, audio) {
        args.extend(["-f", "alsa", "-thread_queue_size", "8", "-i", mic]);
    }
    args.extend([
        "-map",
        "0:v:0",
        "-c:v",
        "rawvideo",
        "-pix_fmt",
        "yuv420p",
        "-threads:v",
        "1",
    ]);
    if audio.is_some() {
        args.extend([
            "-map",
            if windows { "0:a:0" } else { "1:a:0" },
            "-c:a",
            "pcm_s16le",
        ]);
    } else {
        args.push("-an");
    }
    // A single timestamped pipe keeps picture and sound together without writing a file.
    args.extend([
        "-max_interleave_delta",
        "100000",
        "-flush_packets",
        "1",
        "-f",
        "nut",
        "pipe:1",
    ]);
    args.into_iter().map(str::to_owned).collect()
}

fn drain(stream: ChildStderr) -> JoinHandle<Vec<String>> {
    thread::spawn(move || {
        let mut errors = Vec::new();
        for line in BufReader::new(stream).lines().map_while(Result::ok) {
            if errors.len() < 5 && !line.trim().is_empty() {
                errors.push(line.chars().take(240).collect());
            }
        }
        errors
    })
}

pub struct Playback {
    capture: Child,
    player: Child,
    logs: Vec<JoinHandle<Vec<String>>>,
}

fn stop_child(child: &mut Child) {
    if !matches!(child.try_wait(), Ok(Some(_))) {
        let _ = child.kill();
    }
    let _ = child.wait();
}

impl Playback {
    pub fn start(
        video: &str,
        audio: Option<&str>,
        mode: Mode,
        fullscreen: bool,
        volume: u8,
    ) -> Result<Self, String> {
        let mut capture = tool("ffmpeg")
            .args(capture_args(cfg!(windows), video, audio, mode))
            .stdin(Stdio::null())
            .stdout(Stdio::piped())
            .stderr(Stdio::piped())
            .spawn()
            .map_err(|e| format!("Cannot run ffmpeg: {e}"))?;
        let mut play = tool("ffplay");
        play.args([
            "-hide_banner",
            "-loglevel",
            "error",
            "-autoexit",
            "-framedrop",
            "-sync",
            "audio",
            "-probesize",
            "32768",
            "-analyzeduration",
            "1",
            "-window_title",
            "Portview · Live",
            "-volume",
            &volume.to_string(),
        ]);
        if fullscreen {
            play.arg("-fs");
        }
        let result = play
            .args(["-f", "nut", "-i", "pipe:0"])
            .stdin(capture.stdout.take().unwrap())
            .stdout(Stdio::null())
            .stderr(Stdio::piped())
            .spawn();
        let mut player = match result {
            Ok(child) => child,
            Err(e) => {
                stop_child(&mut capture);
                return Err(format!("Cannot run ffplay: {e}"));
            }
        };
        let logs = vec![
            drain(capture.stderr.take().unwrap()),
            drain(player.stderr.take().unwrap()),
        ];
        Ok(Self {
            capture,
            player,
            logs,
        })
    }

    pub fn finished(&mut self) -> Option<String> {
        let player = self.player.try_wait();
        let capture = self.capture.try_wait();
        if matches!(player, Ok(None)) && matches!(capture, Ok(None)) {
            return None;
        }
        let closed = matches!(player,Ok(Some(s)) if s.success()) && matches!(capture, Ok(None));
        stop_child(&mut self.player);
        stop_child(&mut self.capture);
        let messages: Vec<_> = self
            .logs
            .drain(..)
            .flat_map(|t| t.join().unwrap_or_default())
            .collect();
        if closed || messages.is_empty() && matches!(player,Ok(Some(s)) if s.success()) {
            return Some("Preview closed.".into());
        }
        let details = messages
            .first()
            .map(String::as_str)
            .unwrap_or("Check the USB connection.");
        Some(format!(
            "Preview ended. Check your inputs or use Device default.\n{details}"
        ))
    }
}
impl Drop for Playback {
    fn drop(&mut self) {
        stop_child(&mut self.player);
        stop_child(&mut self.capture);
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn windows_uses_one_combined_input_without_shell_quoting() {
        let args = capture_args(true, "USB Video", Some("USB Audio (2)"), Mode::FullHd60);
        assert!(args.contains(&"video=USB Video:audio=USB Audio (2)".into()));
        assert!(args.contains(&"0:a:0".into()));
        assert!(args.contains(&"1920x1080".into()));
    }
    #[test]
    fn linux_maps_the_second_input_only_when_requested() {
        let silent = capture_args(false, "/dev/video0", None, Mode::Auto);
        assert!(silent.contains(&"-an".into()));
        assert!(!silent.contains(&"alsa".into()));
        assert!(!silent.contains(&"-framerate".into()));
        let audio = capture_args(false, "/dev/video0", Some("plughw:2,0"), Mode::Hd60);
        assert!(audio.contains(&"1:a:0".into()));
        assert!(audio.contains(&"plughw:2,0".into()));
    }
}
