#![cfg_attr(all(windows, not(debug_assertions)), windows_subsystem = "windows")]

mod devices;
mod playback;

use devices::{Input, Inputs};
use eframe::egui::{self, Color32, RichText};
use playback::{Mode, Playback};
use std::sync::mpsc::{self, Receiver};
use std::time::Duration;

const AMBER: Color32 = Color32::from_rgb(255, 166, 81);
const INK: Color32 = Color32::from_rgb(20, 23, 25);

struct Portview {
    brand: egui::TextureHandle,
    devices: Inputs,
    scanning: Option<Receiver<Result<Inputs, String>>>,
    video: Option<usize>,
    audio: Option<usize>,
    mode: Mode,
    fullscreen: bool,
    volume: u8,
    stream: Option<Playback>,
    message: String,
}

impl Portview {
    fn new(ctx: &egui::Context) -> Self {
        let mut app = Self {
            brand: ctx.load_texture("brand", icon_image(), egui::TextureOptions::LINEAR),
            devices: Inputs::default(),
            scanning: None,
            video: None,
            audio: None,
            mode: Mode::Auto,
            fullscreen: true,
            volume: 75,
            stream: None,
            message: String::new(),
        };
        app.refresh();
        app
    }

    fn refresh(&mut self) {
        let (send, receive) = mpsc::channel();
        self.scanning = Some(receive);
        self.message = "Looking for capture devices…".into();
        std::thread::spawn(move || {
            let _ = send.send(devices::discover());
        });
    }

    fn poll(&mut self) {
        if let Some(scan) = &self.scanning {
            let result = match scan.try_recv() {
                Ok(result) => result,
                Err(mpsc::TryRecvError::Empty) => return,
                Err(_) => Err("Device scan stopped. Click Refresh to retry.".into()),
            };
            self.scanning = None;
            self.video = None;
            self.audio = None;
            self.devices = Inputs::default();
            match result {
                Ok(devices) => {
                    self.video = devices::preferred(&devices.video);
                    self.audio = devices::preferred(&devices.audio);
                    self.message = if devices.video.is_empty() {
                        "Connect your USB capture card, then click Refresh.".into()
                    } else {
                        "Select the capture card for both picture and sound.".into()
                    };
                    self.devices = devices;
                }
                Err(message) => self.message = message,
            }
        }
        if let Some(message) = self.stream.as_mut().and_then(Playback::finished) {
            self.stream = None;
            self.message = message;
        }
    }

    fn toggle(&mut self) {
        if self.stream.take().is_some() {
            self.message = "Preview stopped.".into();
            return;
        }
        let Some(video) = self.video else { return };
        let audio = self.audio.map(|i| self.devices.audio[i].id.as_str());
        match Playback::start(
            &self.devices.video[video].id,
            audio,
            self.mode,
            self.fullscreen,
            self.volume,
        ) {
            Ok(playback) => {
                self.stream = Some(playback);
                self.message =
                    "Preview open. Press F for full screen or Esc to close the player.".into();
            }
            Err(error) => self.message = error,
        }
    }
}

fn input_menu(
    ui: &mut egui::Ui,
    label: &str,
    inputs: &[Input],
    index: &mut Option<usize>,
    placeholder: &str,
) {
    ui.label(RichText::new(label).color(Color32::LIGHT_GRAY));
    let name = index
        .map(|i| inputs[i].name.as_str())
        .unwrap_or(placeholder);
    egui::ComboBox::from_id_salt(label)
        .width(ui.available_width())
        .selected_text(name)
        .show_ui(ui, |ui| {
            ui.selectable_value(index, None, placeholder);
            for (i, input) in inputs.iter().enumerate() {
                ui.selectable_value(index, Some(i), &input.name);
            }
        });
}

impl eframe::App for Portview {
    fn update(&mut self, ctx: &egui::Context, _: &mut eframe::Frame) {
        self.poll();
        let busy = self.scanning.is_some() || self.stream.is_some();
        if busy {
            ctx.request_repaint_after(Duration::from_millis(150));
        }
        egui::CentralPanel::default().frame(egui::Frame::new().fill(INK).inner_margin(24)).show(ctx, |ui| {
            ui.spacing_mut().item_spacing.y = 8.0;
            ui.spacing_mut().interact_size.y = 32.0;
            ui.horizontal(|ui| {
                ui.image((self.brand.id(), egui::vec2(40.0,40.0)));
                ui.label(RichText::new("Portview").strong().size(27.0));
                ui.with_layout(egui::Layout::right_to_left(egui::Align::Center), |ui| {
                    if ui.add_enabled(!busy, egui::Button::new("  Refresh  ")).clicked() { self.refresh(); }
                });
            });
            ui.separator();
            ui.add_enabled_ui(!busy, |ui| {
                input_menu(ui, "Video input", &self.devices.video, &mut self.video, "Choose a capture card");
                input_menu(ui, "Audio input", &self.devices.audio, &mut self.audio, "No audio");
                ui.columns(2, |columns| {
                    columns[0].label("Video mode");
                    egui::ComboBox::from_id_salt("mode").width(columns[0].available_width())
                        .selected_text(self.mode.label()).show_ui(&mut columns[0], |ui| {
                            for mode in [Mode::Auto,Mode::FullHd60,Mode::FullHd30,Mode::Hd60] {
                                ui.selectable_value(&mut self.mode,mode,mode.label());
                            }
                        });
                    columns[1].label("Volume");
                    columns[1].add(egui::Slider::new(&mut self.volume, 0..=100).suffix("%"));
                });
                ui.checkbox(&mut self.fullscreen, "Open in full screen");
            });
            let label = if self.stream.is_some() { "Stop preview" } else { "Start preview" };
            let button = egui::Button::new(RichText::new(label).strong().color(INK))
                .fill(AMBER).min_size(egui::vec2(ui.available_width(),40.0));
            if ui.add_enabled(self.scanning.is_none() && self.video.is_some(),button).clicked() { self.toggle(); }
            ui.label(&self.message);
            ui.add_space(3.0);
            ui.weak("Player controls    F   Full screen     M   Mute     9 / 0   Volume     Esc   Close");
        });
    }
}

fn icon_image() -> egui::ColorImage {
    let image = image::load_from_memory(include_bytes!("../icon.png"))
        .unwrap()
        .resize_exact(80, 80, image::imageops::FilterType::Triangle)
        .into_rgba8();
    egui::ColorImage::from_rgba_unmultiplied([80, 80], image.as_raw())
}

fn main() -> eframe::Result<()> {
    let icon = eframe::icon_data::from_png_bytes(include_bytes!("../icon.png")).unwrap();
    let options = eframe::NativeOptions {
        viewport: egui::ViewportBuilder::default()
            .with_inner_size([535.0, 484.0])
            .with_min_inner_size([510.0, 480.0])
            .with_icon(icon),
        ..Default::default()
    };
    eframe::run_native(
        "Portview",
        options,
        Box::new(|cc| {
            cc.egui_ctx.set_visuals(egui::Visuals::dark());
            Ok(Box::new(Portview::new(&cc.egui_ctx)))
        }),
    )
}
