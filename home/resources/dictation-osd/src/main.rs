//! Панелька диктовки снизу по центру: эквалайзер микрофона и волна распознавания.
//!
//! Состояние пишет скрипт dictate в $XDG_RUNTIME_DIR/dictate/status (1-я строка:
//! recording | transcribing | idle). dictate запускает панель на время диктовки,
//! а она сама выходит, когда скроется.
//! Цвета — из шаблона Noctalia (~/.config/dictation-osd/colors.json), уровни микрофона —
//! от cava (env DICTATE_OSD_CAVA — её конфиг). Фон — обычная прозрачность (OPACITY).

use std::{
    f32::consts::TAU,
    fs,
    os::{fd::AsRawFd, unix::process::CommandExt},
    process::{Child, Command, Stdio},
    time::{Duration, Instant},
};

use smithay_client_toolkit::{
    compositor::{CompositorHandler, CompositorState, Region},
    delegate_compositor, delegate_layer, delegate_output, delegate_registry, delegate_shm,
    output::{OutputHandler, OutputState},
    reexports::{
        calloop::{
            generic::Generic,
            timer::{TimeoutAction, Timer},
            EventLoop, Interest, LoopHandle, Mode as IoMode, PostAction, RegistrationToken,
        },
        calloop_wayland_source::WaylandSource,
        client::{
            delegate_noop,
            globals::registry_queue_init,
            protocol::{wl_output, wl_shm, wl_surface},
            Connection, Dispatch, QueueHandle,
        },
    },
    registry::{ProvidesRegistryState, RegistryState},
    registry_handlers,
    shell::{
        wlr_layer::{
            Anchor, KeyboardInteractivity, Layer, LayerShell, LayerShellHandler, LayerSurface,
            LayerSurfaceConfigure,
        },
        WaylandSurface,
    },
    shm::{slot::SlotPool, Shm, ShmHandler},
};
use tiny_skia::{
    Color, FillRule, GradientStop, LinearGradient, Paint, PathBuilder, Pixmap, Point, SpreadMode, Stroke,
    Transform,
};
use wayland_protocols::wp::{
    fractional_scale::v1::client::{
        wp_fractional_scale_manager_v1::WpFractionalScaleManagerV1,
        wp_fractional_scale_v1::{self, WpFractionalScaleV1},
    },
    viewporter::client::{wp_viewport::WpViewport, wp_viewporter::WpViewporter},
};

// ── Геометрия (логические пиксели) ──
const BARS: usize = 10;
const BAR_W: f32 = 3.0;
const BAR_GAP: f32 = 3.0;
const BAR_MIN: f32 = 3.0;
const BAR_MAX: f32 = 22.0;
const EQ_W: f32 = BARS as f32 * (BAR_W + BAR_GAP) - BAR_GAP;
const PAD: f32 = 24.0; // отступ эквалайзера от краёв панели
const DW: f32 = EQ_W + 2.0 * PAD; // макет панели, до масштаба
const DH: f32 = 32.0;
const RADIUS: f32 = 13.0; // скругление; в rules.kdl geometry-corner-radius = RADIUS × SCALE
const OPACITY: f32 = 0.87; // прозрачность панели
const RIM: f32 = 0.35; // прозрачность тонкой обводки: заметна, но слабее эквалайзера
const SCALE: f32 = 1.045; // вся панель на 4% крупнее макета
const W: u32 = (DW * SCALE + 0.5) as u32;
const H: u32 = (DH * SCALE + 0.5) as u32;
const MARGIN: f32 = 22.0; // отступ от низа экрана, когда панель выехала

// ── Время ──
const TICK: Duration = Duration::from_millis(22); // ~45 кадров/с, как у cava
const SLIDE: Duration = Duration::from_millis(280); // выезд снизу и проявление
const HIDDEN: f32 = -(H as f32) - 4.0; // отступ, при котором панель за краем экрана

#[derive(Clone, Copy, PartialEq)]
enum Mode {
    Recording,
    Transcribing,
    Idle,
}

#[derive(Clone, Copy)]
struct Rgb(f32, f32, f32);

impl Rgb {
    fn parse(hex: &str) -> Option<Rgb> {
        let h = hex.trim().trim_start_matches('#');
        let v = u32::from_str_radix(h.get(..6)?, 16).ok()?;
        let c = |s: u32| ((v >> s) & 0xff) as f32 / 255.0;
        Some(Rgb(c(16), c(8), c(0)))
    }
    fn mix(self, o: Rgb, t: f32) -> Rgb {
        Rgb(self.0 + (o.0 - self.0) * t, self.1 + (o.1 - self.1) * t, self.2 + (o.2 - self.2) * t)
    }
    fn with_alpha(self, a: f32) -> Color {
        Color::from_rgba(self.0, self.1, self.2, a.clamp(0.0, 1.0)).unwrap()
    }
}

struct Colors {
    surface: Rgb,
    primary: Rgb,
    tertiary: Rgb,
}

impl Colors {
    /// Палитра Noctalia; запасные цвета — если шаблон ещё не сгенерирован
    fn load() -> Colors {
        let path = format!("{}/.config/dictation-osd/colors.json", env("HOME", ""));
        let json: serde_json::Value =
            fs::read_to_string(path).ok().and_then(|s| serde_json::from_str(&s).ok()).unwrap_or_default();
        let get = |k: &str, fallback: &str| {
            json.get(k).and_then(|x| x.as_str()).and_then(Rgb::parse).or(Rgb::parse(fallback)).unwrap()
        };
        Colors {
            surface: get("surface", "#1f1f28"),
            primary: get("primary", "#7e9cd8"),
            tertiary: get("tertiary", "#957fb8"),
        }
    }
}

/// Видимость панели 0 → 1 с OutCubic: двигает окно и проявляет содержимое
struct Anim {
    from: f32,
    to: f32,
    start: Instant,
}

impl Anim {
    fn value(&self) -> f32 {
        let t = (self.start.elapsed().as_secs_f32() / SLIDE.as_secs_f32()).min(1.0);
        let e = 1.0 - (1.0 - t).powi(3);
        self.from + (self.to - self.from) * e
    }
    fn set(&mut self, to: f32) {
        if to != self.to {
            self.from = self.value();
            self.to = to;
            self.start = Instant::now();
        }
    }
    fn running(&self) -> bool {
        self.start.elapsed() < SLIDE
    }
}

/// Уровни эквалайзера: всё сглаживание и фильтрация шума
struct Equalizer {
    levels: [f32; BARS], // что сейчас нарисовано, 0–100
    floor: [f32; BARS],  // уровень фона по полосам
    floor_ready: bool,
    phase: f32,
}

impl Equalizer {
    fn reset(&mut self) {
        self.levels = [0.0; BARS];
        self.floor_ready = false;
    }

    /// Кадр cava: «a;b;c;…» — 10 чисел 0–100. true — столбики заметно сдвинулись
    fn feed(&mut self, line: &str) -> bool {
        let mut v = [0f32; BARS];
        let mut n = 0;
        for (i, s) in line.split(';').filter(|s| !s.is_empty()).take(BARS).enumerate() {
            v[i] = s.trim().parse().unwrap_or(0.0);
            n += 1;
        }
        if n < BARS {
            return false;
        }
        let mut moved = false;
        for i in 0..BARS {
            let x = v[i];
            // Адаптивный порог шума: фон быстро опускается к тишине и очень
            // медленно поднимается, так гул ноутбука съедается, а речь — нет
            let f = &mut self.floor[i];
            *f = if self.floor_ready { *f + (x - *f) * if x < *f { 0.38 } else { 0.0053 } } else { x };
            // Мягкий потолок: средний голос — средние столбики, к пику
            // подходит только громкая речь
            let t = 100.0 * ((x - *f * 1.3 - 5.0).max(0.0) / 120.0).tanh();
            // Плавный рост и спад: каждый кадр проходим часть пути к цели
            let l = &mut self.levels[i];
            let d = (t - *l) * if t > *l { 0.28 } else { 0.18 };
            *l += d;
            // 0.05 из 100 — сотые доли пикселя: в тишине не перерисовываем
            moved |= d.abs() > 0.05;
        }
        self.floor_ready = true;
        moved
    }

    /// Тихая волна от центра к краям, пока идёт распознавание.
    /// Столбики перетекают в неё из последних уровней речи, без скачка
    fn wave(&mut self) {
        self.phase = (self.phase + 0.06) % TAU;
        let half = BARS / 2;
        for i in 0..BARS {
            let k = if i < half { half - 1 - i } else { i - half } as f32;
            let t = 10.0 + 25.0 * (0.5 + 0.5 * (self.phase - k * 0.6).sin());
            self.levels[i] += (t - self.levels[i]) * 0.079;
        }
    }
}

struct App {
    registry: RegistryState,
    outputs: OutputState,
    shm: Shm,
    pool: SlotPool,
    layer: LayerSurface,
    _viewport: WpViewport, // держит размер в логических пикселях
    _fractional: WpFractionalScaleV1,
    conn: Connection,
    loop_handle: LoopHandle<'static, App>,

    scale120: u32, // масштаб экрана ×120 (1.25 → 150)
    configured: bool,
    exit: bool,
    dirty: bool,

    mode: Mode,
    eq: Equalizer,
    colors: Colors,
    bg: Option<((u32, u32, f32), Pixmap)>, // готовый фон по (ширина, высота, видимость)
    shown: Anim,

    cava_config: Option<String>,
    cava: Option<(Child, RegistrationToken)>,
    cava_buf: Vec<u8>,
    cava_retry: Instant, // когда снова можно запускать cava после её падения
    status_path: String,
}

fn env(k: &str, default: &str) -> String {
    std::env::var(k).unwrap_or_else(|_| default.to_string())
}

impl App {
    fn read_status(&self) -> Mode {
        let s = fs::read_to_string(&self.status_path).unwrap_or_default();
        match s.lines().next().unwrap_or("").trim() {
            "recording" => Mode::Recording,
            "transcribing" => Mode::Transcribing,
            _ => Mode::Idle,
        }
    }

    fn set_mode(&mut self, mode: Mode) {
        if mode == self.mode {
            return;
        }
        self.mode = mode;
        match mode {
            Mode::Recording => {
                self.eq.reset();
                self.start_cava();
            }
            Mode::Transcribing | Mode::Idle => self.stop_cava(),
        }
        self.shown.set(if mode == Mode::Idle { 0.0 } else { 1.0 });
        self.dirty = true;
    }

    fn start_cava(&mut self) {
        if self.cava.is_some() {
            return;
        }
        let Some(cfg) = self.cava_config.clone() else { return };
        let mut cmd = Command::new("cava");
        cmd.args(["-p", &cfg]).stdin(Stdio::null()).stdout(Stdio::piped()).stderr(Stdio::null());
        // cava умирает вместе с панелью, даже если её убьют
        unsafe {
            cmd.pre_exec(|| {
                libc::prctl(libc::PR_SET_PDEATHSIG, libc::SIGTERM);
                Ok(())
            });
        }
        let Ok(mut child) = cmd.spawn() else { return };
        let stdout = child.stdout.take().unwrap();
        let fd = stdout.as_raw_fd();
        unsafe {
            let fl = libc::fcntl(fd, libc::F_GETFL);
            libc::fcntl(fd, libc::F_SETFL, fl | libc::O_NONBLOCK);
        }
        let token = self
            .loop_handle
            .insert_source(Generic::new(stdout, Interest::READ, IoMode::Level), move |_, _, app| {
                Ok(app.read_cava(fd))
            })
            .unwrap();
        self.cava_buf.clear();
        self.cava = Some((child, token));
    }

    fn stop_cava(&mut self) {
        if let Some((mut child, token)) = self.cava.take() {
            self.loop_handle.remove(token);
            let _ = child.kill();
            let _ = child.wait();
        }
    }

    fn read_cava(&mut self, fd: i32) -> PostAction {
        let mut buf = [0u8; 4096];
        loop {
            let n = unsafe { libc::read(fd, buf.as_mut_ptr().cast(), buf.len()) };
            if n == 0 {
                // cava упала: убираем её, tick перезапустит (не чаще раза в секунду)
                if let Some((mut child, _)) = self.cava.take() {
                    let _ = child.wait();
                }
                self.cava_retry = Instant::now() + Duration::from_secs(1);
                return PostAction::Remove;
            }
            if n < 0 {
                break; // EAGAIN: всё прочитали
            }
            self.cava_buf.extend_from_slice(&buf[..n as usize]);
        }
        let mut start = 0;
        while let Some(pos) = self.cava_buf[start..].iter().position(|&b| b == b'\n') {
            if let Ok(s) = std::str::from_utf8(&self.cava_buf[start..start + pos]) {
                self.dirty |= self.eq.feed(s);
            }
            start += pos + 1;
        }
        self.cava_buf.drain(..start);
        PostAction::Continue
    }

    fn tick(&mut self) {
        if self.mode == Mode::Transcribing {
            self.eq.wave();
            self.dirty = true;
        }
        if self.mode == Mode::Recording && self.cava.is_none() && Instant::now() >= self.cava_retry {
            self.cava_retry = Instant::now() + Duration::from_secs(1);
            self.start_cava();
        }
        let animating = self.shown.running();
        if self.mode == Mode::Idle && !animating {
            self.exit = true;
            return;
        }
        if animating {
            let margin = HIDDEN + (MARGIN - HIDDEN) * self.shown.value();
            self.layer.set_margin(0, 0, margin.round() as i32, 0);
            self.dirty = true;
        }
        if self.dirty && self.configured {
            self.draw();
        }
    }

    fn draw(&mut self) {
        self.dirty = false;
        let scale = self.scale120 as f32 / 120.0;
        let bw = (W as f32 * scale).round() as u32;
        let bh = (H as f32 * scale).round() as u32;
        let tf = Transform::from_scale(bw as f32 / DW, bh as f32 / DH); // макет → физические пиксели
        let alpha = self.shown.value();
        // Фон меняется только при выезде и смене масштаба — в остальное время берём готовый
        let key = (bw, bh, alpha);
        let mut pixmap = match &self.bg {
            Some((k, bg)) if *k == key => bg.clone(),
            _ => {
                let Some(bg) = self.background(bw, bh, alpha, tf) else { return };
                self.bg = Some((key, bg.clone()));
                bg
            }
        };
        let mut paint = Paint { anti_alias: true, ..Paint::default() };

        // Столбики: к краям цвет плавно уходит от primary к tertiary
        let x0 = PAD;
        for (i, &lv) in self.eq.levels.iter().enumerate() {
            let h = BAR_MIN + (BAR_MAX - BAR_MIN) * lv.clamp(0.0, 100.0) / 100.0;
            let x = x0 + i as f32 * (BAR_W + BAR_GAP);
            let y = (DH - h) / 2.0;
            let d = (i as f32 - BARS as f32 / 2.0).abs() / BARS as f32;
            paint.set_color(self.colors.primary.mix(self.colors.tertiary, d).with_alpha(alpha));
            if let Some(p) = rrect(x, y, BAR_W, h, BAR_W / 2.0) {
                pixmap.fill_path(&p, &paint, FillRule::Winding, tf, None);
            }
        }

        let stride = bw as i32 * 4;
        let Ok((buffer, canvas)) =
            self.pool.create_buffer(bw as i32, bh as i32, stride, wl_shm::Format::Argb8888)
        else {
            return;
        };
        // tiny-skia: premultiplied RGBA → wl_shm ARGB8888 (в памяти BGRA)
        for (dst, src) in canvas.chunks_exact_mut(4).zip(pixmap.data().chunks_exact(4)) {
            dst[0] = src[2];
            dst[1] = src[1];
            dst[2] = src[0];
            dst[3] = src[3];
        }
        let surface = self.layer.wl_surface();
        surface.damage_buffer(0, 0, bw as i32, bh as i32);
        let _ = buffer.attach_to(surface);
        self.layer.commit();
        let _ = self.conn.flush();
    }

    /// Обычная прозрачность: сплошная заливка цветом surface, альфа 0.95
    fn background(&self, bw: u32, bh: u32, alpha: f32, tf: Transform) -> Option<Pixmap> {
        let mut pixmap = Pixmap::new(bw, bh)?;
        let mut paint = Paint { anti_alias: true, ..Paint::default() };
        paint.set_color(self.colors.surface.with_alpha(OPACITY * alpha));
        if let Some(p) = rrect(0.0, 0.0, DW, DH, RADIUS) {
            pixmap.fill_path(&p, &paint, FillRule::Winding, tf, None);
        }
        // Обводка: тонкая, градиент акцентов primary → tertiary, приглушённая
        let (c1, c2) =
            (self.colors.primary.with_alpha(RIM * alpha), self.colors.tertiary.with_alpha(RIM * alpha));
        let stops = vec![GradientStop::new(0.0, c1), GradientStop::new(1.0, c2)];
        if let (Some(p), Some(sh)) = (
            rrect(0.5, 0.5, DW - 1.0, DH - 1.0, RADIUS - 0.5),
            LinearGradient::new(
                Point::from_xy(0.0, 0.0),
                Point::from_xy(DW, DH),
                stops,
                SpreadMode::Pad,
                Transform::identity(),
            ),
        ) {
            paint.shader = sh;
            pixmap.stroke_path(&p, &paint, &Stroke { width: 1.0, ..Stroke::default() }, tf, None);
        }
        Some(pixmap)
    }
}

/// Скруглённый прямоугольник (кубические дуги)
fn rrect(x: f32, y: f32, w: f32, h: f32, r: f32) -> Option<tiny_skia::Path> {
    let r = r.min(w / 2.0).min(h / 2.0);
    let k = r * 0.552_284_8;
    let mut pb = PathBuilder::new();
    pb.move_to(x + r, y);
    pb.line_to(x + w - r, y);
    pb.cubic_to(x + w - r + k, y, x + w, y + r - k, x + w, y + r);
    pb.line_to(x + w, y + h - r);
    pb.cubic_to(x + w, y + h - r + k, x + w - r + k, y + h, x + w - r, y + h);
    pb.line_to(x + r, y + h);
    pb.cubic_to(x + r - k, y + h, x, y + h - r + k, x, y + h - r);
    pb.line_to(x, y + r);
    pb.cubic_to(x, y + r - k, x + r - k, y, x + r, y);
    pb.close();
    pb.finish()
}

/// inotify на каталог состояния: dictate меняет status через mv
fn watch_status(dir: &str) -> Option<std::fs::File> {
    use std::os::fd::FromRawFd;
    let fd = unsafe { libc::inotify_init1(libc::IN_NONBLOCK | libc::IN_CLOEXEC) };
    if fd < 0 {
        return None;
    }
    let path = std::ffi::CString::new(dir).ok()?;
    let mask = libc::IN_MOVED_TO | libc::IN_CLOSE_WRITE;
    if unsafe { libc::inotify_add_watch(fd, path.as_ptr(), mask) } < 0 {
        return None;
    }
    Some(unsafe { std::fs::File::from_raw_fd(fd) })
}

fn main() {
    let runtime = env("XDG_RUNTIME_DIR", "/tmp");
    let state_dir = format!("{runtime}/dictate");
    let status_path = format!("{state_dir}/status");

    let conn = Connection::connect_to_env().expect("нет Wayland");
    let (globals, event_queue) = registry_queue_init::<App>(&conn).unwrap();
    let qh = event_queue.handle();
    let mut event_loop: EventLoop<App> = EventLoop::try_new().unwrap();
    let loop_handle = event_loop.handle();
    WaylandSource::new(conn.clone(), event_queue).insert(loop_handle.clone()).unwrap();

    let compositor = CompositorState::bind(&globals, &qh).expect("нет wl_compositor");
    let layer_shell = LayerShell::bind(&globals, &qh).expect("нет layer-shell");
    let shm = Shm::bind(&globals, &qh).expect("нет wl_shm");

    let surface = compositor.create_surface(&qh);
    // Пустая область ввода: клики проходят сквозь панель
    if let Ok(region) = Region::new(&compositor) {
        surface.set_input_region(Some(region.wl_region()));
    }
    // Дробный масштаб (1.25): рисуем в физических пикселях, viewport сжимает до логических
    let viewporter: WpViewporter = globals.bind(&qh, 1..=1, ()).expect("нет wp_viewporter");
    let fractional: WpFractionalScaleManagerV1 = globals.bind(&qh, 1..=1, ()).expect("нет fractional-scale");
    let viewport = viewporter.get_viewport(&surface, &qh, ());
    viewport.set_destination(W as i32, H as i32);
    let fractional = fractional.get_fractional_scale(&surface, &qh, ());

    let layer = layer_shell.create_layer_surface(&qh, surface, Layer::Overlay, Some("dictation-osd"), None);
    layer.set_anchor(Anchor::BOTTOM);
    layer.set_size(W, H);
    layer.set_exclusive_zone(0);
    layer.set_keyboard_interactivity(KeyboardInteractivity::None);
    layer.set_margin(0, 0, HIDDEN as i32, 0);
    layer.commit();

    let pool = SlotPool::new((W * H * 4 * 4) as usize, &shm).expect("нет пула shm");

    let mut app = App {
        registry: RegistryState::new(&globals),
        outputs: OutputState::new(&globals, &qh),
        shm,
        pool,
        layer,
        _viewport: viewport,
        _fractional: fractional,
        conn,
        loop_handle: loop_handle.clone(),
        scale120: 120,
        configured: false,
        exit: false,
        dirty: true,
        mode: Mode::Idle,
        eq: Equalizer { levels: [0.0; BARS], floor: [0.0; BARS], floor_ready: false, phase: 0.0 },
        colors: Colors::load(),
        bg: None,
        shown: Anim { from: 0.0, to: 0.0, start: Instant::now() },
        cava_config: std::env::var("DICTATE_OSD_CAVA").ok(),
        cava: None,
        cava_buf: Vec::new(),
        cava_retry: Instant::now(),
        status_path,
    };

    // Состояние при старте: панель запускают уже с «recording»
    let mode = app.read_status();
    if mode == Mode::Idle {
        return;
    }
    app.set_mode(mode);

    if let Some(file) = watch_status(&state_dir) {
        let fd = file.as_raw_fd();
        loop_handle
            .insert_source(Generic::new(file, Interest::READ, IoMode::Level), move |_, _, app| {
                let mut buf = [0u8; 4096];
                while unsafe { libc::read(fd, buf.as_mut_ptr().cast(), buf.len()) } > 0 {}
                let mode = app.read_status();
                app.set_mode(mode);
                Ok(PostAction::Continue)
            })
            .unwrap();
    }

    loop_handle
        .insert_source(Timer::from_duration(TICK), |_, _, app| {
            app.tick();
            TimeoutAction::ToDuration(TICK)
        })
        .unwrap();

    while !app.exit {
        if event_loop.dispatch(None, &mut app).is_err() {
            break;
        }
    }
    app.stop_cava();
}

// ── Wayland-обработчики ──

impl CompositorHandler for App {
    fn scale_factor_changed(
        &mut self, _: &Connection, _: &QueueHandle<Self>, _: &wl_surface::WlSurface, _: i32,
    ) {
    }
    fn transform_changed(
        &mut self, _: &Connection, _: &QueueHandle<Self>, _: &wl_surface::WlSurface, _: wl_output::Transform,
    ) {
    }
    fn frame(&mut self, _: &Connection, _: &QueueHandle<Self>, _: &wl_surface::WlSurface, _: u32) {}
    fn surface_enter(
        &mut self, _: &Connection, _: &QueueHandle<Self>, _: &wl_surface::WlSurface, _: &wl_output::WlOutput,
    ) {
    }
    fn surface_leave(
        &mut self, _: &Connection, _: &QueueHandle<Self>, _: &wl_surface::WlSurface, _: &wl_output::WlOutput,
    ) {
    }
}

impl OutputHandler for App {
    fn output_state(&mut self) -> &mut OutputState {
        &mut self.outputs
    }
    fn new_output(&mut self, _: &Connection, _: &QueueHandle<Self>, _: wl_output::WlOutput) {}
    fn update_output(&mut self, _: &Connection, _: &QueueHandle<Self>, _: wl_output::WlOutput) {}
    fn output_destroyed(&mut self, _: &Connection, _: &QueueHandle<Self>, _: wl_output::WlOutput) {}
}

impl LayerShellHandler for App {
    fn closed(&mut self, _: &Connection, _: &QueueHandle<Self>, _: &LayerSurface) {
        self.exit = true;
    }
    fn configure(
        &mut self, _: &Connection, _: &QueueHandle<Self>, _: &LayerSurface, _: LayerSurfaceConfigure, _: u32,
    ) {
        self.configured = true;
        self.dirty = true;
        self.draw();
    }
}

impl ShmHandler for App {
    fn shm_state(&mut self) -> &mut Shm {
        &mut self.shm
    }
}

impl ProvidesRegistryState for App {
    fn registry(&mut self) -> &mut RegistryState {
        &mut self.registry
    }
    registry_handlers![OutputState];
}

impl Dispatch<WpFractionalScaleV1, ()> for App {
    fn event(
        app: &mut Self, _: &WpFractionalScaleV1, event: wp_fractional_scale_v1::Event, _: &(),
        _: &Connection, _: &QueueHandle<Self>,
    ) {
        if let wp_fractional_scale_v1::Event::PreferredScale { scale } = event {
            app.scale120 = scale;
            app.dirty = true;
        }
    }
}

delegate_noop!(App: ignore WpFractionalScaleManagerV1);
delegate_noop!(App: ignore WpViewporter);
delegate_noop!(App: ignore WpViewport);

delegate_compositor!(App);
delegate_output!(App);
delegate_shm!(App);
delegate_layer!(App);
delegate_registry!(App);
