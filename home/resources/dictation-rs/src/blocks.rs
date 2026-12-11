//! Нарезка растущей записи на блоки и склейка текста — порт прежнего
//! blockwise-воркера: те же 5–8 с, пауза 300 мс ниже −35 дБ, 1 с нахлёста.

pub const FRAME: usize = 640; // 20 мс, моно PCM16 16 кГц
const MIN_BLOCK: usize = 5 * 32_000;
const MAX_BLOCK: usize = 8 * 32_000;
const QUIET: usize = 32_000 * 3 / 10;
const OVERLAP: usize = 32_000;
const SILENCE: f64 = (32768.0 * 0.018) * (32768.0 * 0.018);

pub struct Chunker {
    pending: Vec<u8>,
    quiet: usize,
    overlap: bool,
    fresh: bool,
}

impl Default for Chunker {
    fn default() -> Self {
        Self { pending: Vec::new(), quiet: 0, overlap: false, fresh: false }
    }
}

impl Chunker {
    /// Возвращает готовый блок и признак нахлёста с предыдущим.
    pub fn push(&mut self, frame: &[u8]) -> Option<(Vec<u8>, bool)> {
        self.pending.extend_from_slice(frame);
        self.fresh = true;
        let energy = frame.chunks_exact(2).map(|s| (i16::from_le_bytes([s[0], s[1]]) as f64).powi(2)).sum::<f64>()
            / (frame.len() / 2) as f64;
        self.quiet = if energy < SILENCE { self.quiet + frame.len() } else { 0 };
        let pause = self.pending.len() >= MIN_BLOCK && self.quiet >= QUIET;
        if !pause && self.pending.len() < MAX_BLOCK {
            return None;
        }
        let block = std::mem::take(&mut self.pending);
        let overlap = self.overlap;
        self.overlap = !pause;
        if !pause {
            self.pending = block[block.len() - OVERLAP..].to_vec();
        }
        self.quiet = 0;
        self.fresh = false;
        Some((block, overlap))
    }

    pub fn finish(&self) -> Option<(Vec<u8>, bool)> {
        (self.fresh && !self.pending.is_empty()).then(|| (self.pending.clone(), self.overlap))
    }
}

fn normalized(word: &str) -> String {
    word.trim_matches(|c: char| !(c.is_alphanumeric() || c == '_')).to_lowercase()
}

/// Убирает точные повторы слов на стыке блоков; 2–12 слов, как раньше.
pub fn join(previous: &str, current: &str, overlap: bool) -> String {
    let left: Vec<&str> = previous.split_whitespace().collect();
    let mut right: Vec<&str> = current.split_whitespace().collect();
    if overlap {
        let limit = 12.min(left.len()).min(right.len());
        for count in (2..=limit).rev() {
            if left[left.len() - count..].iter().map(|w| normalized(w)).eq(right[..count].iter().map(|w| normalized(w))) {
                right.drain(..count);
                break;
            }
        }
    }
    let mut words = left;
    words.append(&mut right);
    words.join(" ")
}

#[cfg(test)]
mod tests {
    use super::*;

    fn pcm(seconds: f64, level: i16) -> Vec<u8> {
        (0..(seconds * 16_000.0).round() as usize).flat_map(|_| level.to_le_bytes()).collect()
    }

    fn blocks(data: &[u8]) -> Vec<(Vec<u8>, bool)> {
        let mut chunker = Chunker::default();
        let mut out = Vec::new();
        for frame in data.chunks(FRAME) {
            if let Some(block) = chunker.push(frame) {
                out.push(block);
            }
        }
        if let Some(block) = chunker.finish() {
            out.push(block);
        }
        out
    }

    #[test]
    fn forced_cuts_keep_overlap_and_all_samples() {
        let data = pcm(21.001, 2000);
        let result = blocks(&data);
        assert_eq!(result[0].0.len(), MAX_BLOCK);
        assert!(!result[0].1);
        assert!(result[1].1);
        let mut restored = result[0].0.clone();
        for (block, overlap) in &result[1..] {
            restored.extend_from_slice(&block[if *overlap { OVERLAP } else { 0 }..]);
        }
        assert_eq!(restored, data);
    }

    #[test]
    fn pause_boundary_is_causal_and_does_not_overlap() {
        let mut data = pcm(5.0, 2000);
        data.extend(pcm(1.0, 0));
        data.extend(pcm(1.0, 2000));
        let result = blocks(&data);
        assert!(!result[0].1);
        assert!(result[0].0.len() < MAX_BLOCK);
        assert_eq!(result.len(), 2);
        assert!(!result[1].1);
    }

    #[test]
    fn short_final_block_is_not_lost() {
        assert_eq!(blocks(&pcm(0.45, 2000)), vec![(pcm(0.45, 2000), false)]);
    }

    #[test]
    fn exact_forced_boundary_does_not_repeat_its_overlap() {
        // 8 с ровно: граница даёт один блок, повторного хвоста нет
        let data = pcm(8.0, 2000);
        assert_eq!(blocks(&data), vec![(data, false)]);
    }

    #[test]
    fn conservative_text_overlap() {
        assert_eq!(join("один ДВА, три", "два три четыре", true), "один ДВА, три четыре");
        assert_eq!(join("один два", "один два", false), "один два один два");
        assert_eq!(join("один два", "два три", true), "один два два три");
    }
}
