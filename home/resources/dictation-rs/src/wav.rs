//! Чтение растущего WAV от FFmpeg: заголовок дописывается последним, поэтому
//! длину из RIFF не читаем, а отдаём PCM по мере появления байтов.

use std::fs::File;
use std::io::{self, Read, Seek, SeekFrom};
use std::time::{Duration, Instant};

pub struct Growing {
    file: File,
    pub data: u64,
}

impl Growing {
    /// Ждёт появления заголовка с чанком `data` (FFmpeg пишет его первым).
    pub fn open(path: &std::path::Path, done: &std::path::Path) -> io::Result<Self> {
        let deadline = Instant::now() + Duration::from_secs(15);
        loop {
            match File::open(path) {
                Ok(mut file) => match data_offset(&mut file) {
                    Ok(data) => return Ok(Self { file, data }),
                    Err(_) if Instant::now() < deadline && !done.exists() => {
                        std::thread::sleep(Duration::from_millis(20))
                    }
                    Err(error) => return Err(error),
                },
                Err(error) if Instant::now() < deadline && !done.exists() => {
                    let _ = error;
                    std::thread::sleep(Duration::from_millis(20))
                }
                Err(error) => return Err(error),
            }
        }
    }

    pub fn read_at(&mut self, offset: u64, buffer: &mut [u8]) -> io::Result<usize> {
        self.file.seek(SeekFrom::Start(self.data + offset))?;
        self.file.read(buffer)
    }
}

/// Проверяет `fmt` и возвращает смещение PCM.
pub fn data_offset(file: &mut File) -> io::Result<u64> {
    let mut head = vec![0u8; 4096];
    file.seek(SeekFrom::Start(0))?;
    let read = file.read(&mut head)?;
    head.truncate(read);
    if head.len() < 12 || &head[0..4] != b"RIFF" || &head[8..12] != b"WAVE" {
        return Err(io::Error::new(io::ErrorKind::InvalidData, "expected WAV"));
    }
    let mut at = 12;
    while at + 8 <= head.len() {
        let size = u32::from_le_bytes([head[at + 4], head[at + 5], head[at + 6], head[at + 7]]) as usize;
        let body = at + 8;
        match &head[at..at + 4] {
            b"data" => return Ok(body as u64),
            b"fmt " => {
                if body + 16 > head.len() {
                    break;
                }
                let pcm = u16::from_le_bytes([head[body], head[body + 1]]) == 1;
                let channels = u16::from_le_bytes([head[body + 2], head[body + 3]]);
                let rate = u32::from_le_bytes([head[body + 4], head[body + 5], head[body + 6], head[body + 7]]);
                let bits = u16::from_le_bytes([head[body + 14], head[body + 15]]);
                if !pcm || (channels, rate, bits) != (1, 16_000, 16) {
                    return Err(io::Error::new(io::ErrorKind::InvalidData, "expected mono PCM16 at 16000 Hz"));
                }
            }
            _ => {}
        }
        at = body + size + (size & 1);
    }
    Err(io::Error::new(io::ErrorKind::UnexpectedEof, "no data chunk yet"))
}
