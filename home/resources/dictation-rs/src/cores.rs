//! Явная привязка процесса к первому потоку каждого физического ядра:
//! инференс и его потоки не мигрируют по SMT-соседям, ядра делят работу.

use std::fs;

/// Первый CPU каждого физического ядра (по topology/core_id), по возрастанию.
pub fn physical_cores() -> Vec<usize> {
    let mut cores: Vec<(String, usize)> = Vec::new();
    if let Ok(entries) = fs::read_dir("/sys/devices/system/cpu") {
        for entry in entries.flatten() {
            let name = entry.file_name().to_string_lossy().to_string();
            let Some(id) = name.strip_prefix("cpu").filter(|n| n.chars().all(|c| c.is_ascii_digit())) else {
                continue;
            };
            let path = entry.path().join("topology/core_id");
            let Ok(core) = fs::read_to_string(path) else { continue };
            let key = core.trim().to_string();
            let cpu: usize = id.parse().unwrap_or(usize::MAX);
            match cores.iter_mut().find(|(k, _)| *k == key) {
                Some((_, current)) => *current = (*current).min(cpu),
                None => cores.push((key, cpu)),
            }
        }
    }
    let mut cpus: Vec<usize> = cores.into_iter().map(|(_, cpu)| cpu).filter(|c| *c != usize::MAX).collect();
    cpus.sort_unstable();
    if cpus.is_empty() {
        let total = std::thread::available_parallelism().map(|n| n.get()).unwrap_or(2);
        cpus = (0..total.max(2) / 2).collect();
    }
    cpus
}

/// Ставит маску affinity процессу; потоки, созданные после, наследуют её.
pub fn pin(cpus: &[usize]) -> std::io::Result<()> {
    let mut set: libc::cpu_set_t = unsafe { std::mem::zeroed() };
    unsafe {
        libc::CPU_ZERO(&mut set);
        for cpu in cpus {
            libc::CPU_SET(*cpu, &mut set);
        }
        if libc::sched_setaffinity(0, std::mem::size_of::<libc::cpu_set_t>(), &set) != 0 {
            return Err(std::io::Error::last_os_error());
        }
    }
    Ok(())
}

#[cfg(test)]
mod tests {
    #[test]
    fn finds_one_cpu_per_core() {
        let cores = super::physical_cores();
        assert!(!cores.is_empty());
        assert!(cores.iter().all(|c| *c < 4096));
        assert!(cores.windows(2).all(|w| w[0] < w[1]));
    }
}
