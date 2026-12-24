use std::process::Command;

#[derive(Clone, Debug)]
pub struct Input {
    pub name: String,
    pub id: String,
}

#[derive(Default)]
pub struct Inputs {
    pub video: Vec<Input>,
    pub audio: Vec<Input>,
}

pub fn tool(name: &str) -> Command {
    let file = format!("{name}{}", std::env::consts::EXE_SUFFIX);
    let sibling = std::env::current_exe()
        .ok()
        .map(|exe| exe.with_file_name(&file));
    let path = sibling
        .filter(|p| p.is_file())
        .unwrap_or_else(|| file.into());
    let command = Command::new(path);
    #[cfg(windows)]
    let command = {
        use std::os::windows::process::CommandExt;
        let mut hidden = command;
        hidden.creation_flags(0x08000000);
        hidden
    };
    command
}

pub fn discover() -> Result<Inputs, String> {
    for name in ["ffmpeg", "ffplay"] {
        let version = tool(name).arg("-version").output()
            .map_err(|_| format!("Install {name} and add it to PATH, or place it beside Portview. Then click Refresh."))?;
        if !version.status.success() {
            return Err(format!("{name} could not start. Check its installation."));
        }
    }
    platform_inputs()
}

#[cfg(any(windows, test))]
fn directshow(list: &str) -> Inputs {
    let mut devices = Inputs::default();
    for line in list.lines() {
        let Some((_, rest)) = line.split_once('"') else {
            continue;
        };
        let Some((name, kind)) = rest.rsplit_once('"') else {
            continue;
        };
        let input = Input {
            name: name.into(),
            id: name.into(),
        };
        match kind.trim() {
            "(video)" => devices.video.push(input),
            "(audio)" => devices.audio.push(input),
            _ => {}
        }
    }
    devices
}

#[cfg(windows)]
fn platform_inputs() -> Result<Inputs, String> {
    // Listing devices intentionally exits with an error after printing to stderr.
    let output = tool("ffmpeg")
        .args([
            "-hide_banner",
            "-list_devices",
            "true",
            "-f",
            "dshow",
            "-i",
            "dummy",
        ])
        .output()
        .map_err(|e| e.to_string())?;
    let list = String::from_utf8_lossy(&output.stderr);
    if list.contains("Unknown input format") {
        return Err("This FFmpeg build lacks DirectShow support.".into());
    }
    Ok(directshow(&list))
}

#[cfg(any(target_os = "linux", test))]
fn alsa_inputs(pcm: &str) -> Vec<Input> {
    pcm.lines()
        .filter_map(|line| {
            if !line.contains("capture ") {
                return None;
            }
            let (device, description) = line.split_once(':')?;
            let (card, index) = device.trim().split_once('-')?;
            let card = card.parse::<usize>().ok()?;
            let index = index.parse::<usize>().ok()?;
            let id = format!("plughw:{card},{index}");
            let label = description.split(':').next()?.trim();
            Some(Input {
                name: format!("{label} ({id})"),
                id,
            })
        })
        .collect()
}

#[cfg(target_os = "linux")]
fn platform_inputs() -> Result<Inputs, String> {
    use std::fs;
    let mut inputs = Inputs::default();
    if let Ok(entries) = fs::read_dir("/sys/class/video4linux") {
        for entry in entries.flatten() {
            let path = entry.path();
            let node = entry.file_name().to_string_lossy().to_string();
            if !node.starts_with("video") {
                continue;
            }
            let id = format!("/dev/{node}");
            if !std::path::Path::new(&id).exists() {
                continue;
            }
            let name = fs::read_to_string(path.join("name")).unwrap_or_default();
            inputs.video.push(Input {
                name: format!("{} ({id})", name.trim()),
                id,
            });
        }
    }
    inputs.video.sort_by(|a, b| a.id.cmp(&b.id));
    inputs.audio = alsa_inputs(&fs::read_to_string("/proc/asound/pcm").unwrap_or_default());
    for audio in &mut inputs.audio {
        if let Some((_, rest)) = audio.id.split_once(':') {
            if let Some((card, _)) = rest.split_once(',') {
                if let Ok(label) = fs::read_to_string(format!("/proc/asound/card{card}/id")) {
                    audio.name = format!("{} · {}", label.trim(), audio.name);
                }
            }
        }
    }
    Ok(inputs)
}

#[cfg(not(any(windows, target_os = "linux")))]
fn platform_inputs() -> Result<Inputs, String> {
    Err("Use the native macOS app for this platform.".into())
}

pub fn preferred(inputs: &[Input]) -> Option<usize> {
    ["ugreen", "hdmi", "capture", "usb video"]
        .iter()
        .find_map(|term| {
            inputs
                .iter()
                .position(|v| v.name.to_lowercase().contains(term))
        })
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn directshow_filters_aliases_and_prefers_card() {
        let d = directshow(
            r#"[dshow @ 00] "Web Camera" (video)
[dshow @ 00]   Alternative name "@device_pnp_1"
[dshow @ 00] "UGREEN 15389" (video)
[dshow @ 00] "USB Audio (UGREEN 15389)" (audio)"#,
        );
        assert_eq!(d.video.len(), 2);
        assert_eq!(preferred(&d.video), Some(1));
        assert_eq!(d.audio[0].id, "USB Audio (UGREEN 15389)");
    }
    #[test]
    fn linux_handles_playback_and_multidigit_card_numbers() {
        let inputs =
            alsa_inputs("00-03: HDMI : playback 1\n12-01: USB Audio : USB Audio : capture 1");
        assert_eq!(inputs.len(), 1);
        assert_eq!(inputs[0].id, "plughw:12,1");
        assert_eq!(preferred(&inputs), None);
    }
}
