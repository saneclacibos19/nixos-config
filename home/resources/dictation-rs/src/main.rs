//! Распознавание диктовки и файлов одним процессом: модель грузится в него,
//! блоки 5–8 с идут в тот же процесс, порт и HTTP-сервер не нужны.

mod blocks;
mod cores;
mod wav;

use std::fs;
use std::io::{self, Read, Seek, Write};
use std::path::{Path, PathBuf};
use std::time::Duration;
use wavo::{Backend, Model};

const NOT_RECOGNIZED: &str = "Не удалось распознать запись. Аудио сохранено до следующей диктовки.";

fn main() {
    let args: Vec<String> = std::env::args().skip(1).collect();
    let code = match args.as_slice() {
        [mode, rest @ ..] if mode == "worker" && rest.len() == 1 => worker(Path::new(&rest[0])),
        [mode, rest @ ..] if mode == "blocks" && rest.len() == 3 && rest[1] == "--output-dir" => {
            blocks(Path::new(&rest[0]), Path::new(&rest[2]))
        }
        _ => {
            eprintln!("Использование: dictation-asr worker <каталог состояния> | blocks <каталог wav> --output-dir <каталог>");
            std::process::exit(2);
        }
    };
    std::process::exit(if code { 0 } else { 1 });
}

fn model() -> Result<Model, String> {
    let path = std::env::var("DICTATION_MODEL").map_err(|_| "DICTATION_MODEL не задана".to_string())?;
    // DICTATION_PIN=0 — только для замеров без привязки к ядрам.
    if std::env::var_os("DICTATION_PIN").is_none_or(|v| v != "0") {
        if let Err(error) = cores::pin(&cores::physical_cores()) {
            eprintln!("dictation-asr: affinity: {error}");
        }
    }
    // DICTATION_BACKEND=cpu — принудительный CPU там, где GPU недоступен или для замеров.
    let backend = match std::env::var("DICTATION_BACKEND").as_deref() {
        Ok("cpu") => Backend::Cpu,
        _ => Backend::Auto,
    };
    Model::load_with(&path, backend).or_else(|error| match backend {
        // Сбой драйвера GPU не должен оставлять диктовку без распознавания.
        Backend::Auto => {
            eprintln!("dictation-asr: GPU не поднялся ({error}), считаю на CPU");
            Model::load_with(&path, Backend::Cpu)
        }
        _ => Err(error),
    })
    .map_err(|e| format!("модель: {e}"))
}

fn recognize(model: &Model, pcm: &[u8]) -> Result<String, String> {
    let samples: Vec<f32> = pcm.chunks_exact(2).map(|s| i16::from_le_bytes([s[0], s[1]]) as f32 / 32768.0).collect();
    // GigaAM на GPU считает не длиннее 37,5 с: дальше — свой разрез по паузам.
    let text = if samples.len() > 30 * 16_000 {
        model.transcribe_long(&samples, &wavo::Options::default(), |_| std::ops::ControlFlow::Continue(())).map_err(|e| e.to_string())?.text
    } else {
        model.transcribe(&samples).map_err(|e| e.to_string())?.text
    };
    Ok(text.trim().to_string())
}

fn atomic_write(path: &Path, text: &str) -> io::Result<()> {
    let temporary = path.with_file_name(format!("{}.tmp", path.file_name().unwrap().to_string_lossy()));
    let mut file = fs::File::create(&temporary)?;
    file.set_permissions(std::os::unix::fs::PermissionsExt::from_mode(0o600))?;
    file.write_all(text.as_bytes())?;
    fs::rename(&temporary, path)
}

/// Ждёт следующий кусок записи; `None` — запись завершена и дописана.
fn read_chunk(growing: &mut wav::Growing, offset: &mut u64, frame: &mut [u8], done: &Path) -> io::Result<Option<usize>> {
    loop {
        let read = growing.read_at(*offset, frame)?;
        if read > 0 {
            *offset += read as u64;
            return Ok(Some(read));
        }
        if !done.exists() {
            std::thread::sleep(Duration::from_millis(20));
            continue;
        }
        // Повторная проверка после метки: FFmpeg мог дописать между чтениями.
        let read = growing.read_at(*offset, frame)?;
        if read == 0 {
            return Ok(None);
        }
        *offset += read as u64;
        return Ok(Some(read));
    }
}

fn worker(state: &Path) -> bool {
    let done = state.join("recording.done");
    let cancel = state.join("cancel");
    let fail = |state: &Path, error: &str| {
        let _ = atomic_write(&state.join("asr.error"), NOT_RECOGNIZED);
        let _ = atomic_write(&state.join("asr.done"), "");
        eprintln!("dictation-asr: {error}");
    };
    let model = match model() {
        Ok(model) => model,
        Err(error) => {
            fail(state, &error);
            return false;
        }
    };
    let mut growing = match wav::Growing::open(&state.join("recording.wav"), &done) {
        Ok(growing) => growing,
        Err(error) => {
            fail(state, &error.kind().to_string());
            return false;
        }
    };

    let mut text = String::new();
    let mut chunker = blocks::Chunker::default();
    let mut partial: Vec<u8> = Vec::new();
    let mut trailing = [0u8; blocks::FRAME];
    let mut offset = 0u64;
    let mut failed = false;
    let mut finished = false;
    'read: while !cancel.exists() {
        let frame = match read_chunk(&mut growing, &mut offset, &mut trailing, &done) {
            Ok(Some(read)) => &trailing[..read],
            Ok(None) => {
                finished = true;
                break;
            }
            Err(_) => {
                failed = true;
                break;
            }
        };
        partial.extend_from_slice(frame);
        while partial.len() >= blocks::FRAME {
            let block = partial.drain(..blocks::FRAME).collect::<Vec<u8>>();
            let Some((pcm, overlap)) = chunker.push(&block) else { continue };
            if cancel.exists() {
                break 'read;
            }
            match recognize(&model, &pcm) {
                Ok(result) => text = blocks::join(&text, &result, overlap),
                Err(_) => {
                    failed = true;
                    break 'read;
                }
            }
        }
    }

    if finished && !failed && !cancel.exists() {
        // Хвостовой неполный кадр и последний блок короче 8 с не теряются.
        let pushed = (!partial.is_empty()).then(|| chunker.push(&partial)).flatten();
        let last = pushed.or_else(|| chunker.finish());
        if let Some((pcm, overlap)) = last {
            match recognize(&model, &pcm) {
                Ok(result) => text = blocks::join(&text, &result, overlap),
                Err(_) => failed = true,
            }
        }
    }

    if !failed && !cancel.exists() {
        if let Err(error) = atomic_write(&state.join("transcript"), &(text + "\n")) {
            eprintln!("dictation-asr: transcript: {}", error.kind());
            failed = true;
        }
    }
    if failed {
        let _ = atomic_write(&state.join("asr.error"), NOT_RECOGNIZED);
    }
    let _ = atomic_write(&state.join("asr.done"), "");
    !failed
}

/// Распознаёт готовые WAV-блоки из каталога в `<stem>.txt` внутри `--output-dir`.
fn blocks(source: &Path, output: &Path) -> bool {
    let model = match model() {
        Ok(model) => model,
        Err(error) => {
            eprintln!("dictation-asr: {error}");
            return false;
        }
    };
    let mut files: Vec<PathBuf> = match fs::read_dir(source) {
        Ok(entries) => entries.flatten().map(|e| e.path()).filter(|p| p.extension().is_some_and(|e| e == "wav")).collect(),
        Err(error) => {
            eprintln!("dictation-asr: каталог: {}", error.kind());
            return false;
        }
    };
    files.sort();
    if let Err(error) = fs::create_dir_all(output) {
        eprintln!("dictation-asr: каталог результата: {}", error.kind());
        return false;
    }
    for file in files {
        let pcm = match read_pcm(&file) {
            Ok(pcm) => pcm,
            Err(error) => {
                eprintln!("dictation-asr: аудио: {}", error.kind());
                return false;
            }
        };
        let text = match recognize(&model, &pcm) {
            Ok(text) => text,
            Err(error) => {
                eprintln!("dictation-asr: {error}");
                return false;
            }
        };
        let name = format!("{}.txt", file.file_stem().unwrap().to_string_lossy());
        if let Err(error) = atomic_write(&output.join(name), &(text + "\n")) {
            eprintln!("dictation-asr: результат: {}", error.kind());
            return false;
        }
    }
    true
}

fn read_pcm(path: &Path) -> io::Result<Vec<u8>> {
    let mut file = fs::File::open(path)?;
    let start = wav::data_offset(&mut file)?;
    file.seek(std::io::SeekFrom::Start(start))?;
    let mut pcm = Vec::new();
    file.read_to_end(&mut pcm)?;
    Ok(pcm)
}
