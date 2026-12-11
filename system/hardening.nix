{ ... }:
{
  # ─── Железо и прошивки ───
  # fwupd оставлен выключенным (это и так значение по умолчанию): демон (~7 МБ)
  # и fwupd-refresh.timer висели постоянно. Цена: прошивки BIOS/EC/SSD больше не
  # обновляются автоматически. Для разовой проверки — `nix shell nixpkgs#fwupd`.

  # Аппаратный watchdog AMD — никем не используется
  boot.blacklistedKernelModules = [ "sp5100_tco" ];

  # ─── Память ───
  # Сжатый swap в RAM (zstd)
  zramSwap = {
    enable = true;
    algorithm = "zstd";
    memoryPercent = 50;
  };

  # Запас за zram: ядро сначала сжимает в RAM-диск (prio 5), на диск уходит
  # только переполнение (prio 1). Без этого при заполненной zram сразу OOM.
  swapDevices = [
    {
      device = "/var/swapfile";
      size = 4096;
      priority = 1;
    }
  ];

  # Чтение файлов не пишет время доступа на диск
  fileSystems."/".options = [ "noatime" ];

  # ─── Ядро и sysctl ───
  # Тюнинг VM под zram: горячие страницы дольше живут в RAM, меньше сжатия
  # и распаковки. Дисковый swap — только страховка, а не рабочий объём.
  # Сетевое ужесточение. rp_filter не трогаем: он ослаблен под throne-tun/ZeroTier.
  boot.kernel.sysctl = {
    "vm.swappiness" = 100;
    "vm.page-cluster" = 0;
    "vm.watermark_scale_factor" = 125;

    "net.ipv4.conf.all.accept_redirects" = 0;
    "net.ipv4.conf.default.accept_redirects" = 0;
    "net.ipv4.conf.all.send_redirects" = 0;
    "net.ipv4.conf.default.send_redirects" = 0;
    "net.ipv4.conf.all.log_martians" = 1;
    "net.ipv6.conf.all.accept_redirects" = 0;
    "net.ipv6.conf.default.accept_redirects" = 0;
    # Приватные адреса IPv6 вместо стабильного MAC-based адреса уже включает NixOS.
    # Скрыть адреса ядра от непривилегированных процессов.
    "kernel.kptr_restrict" = 2;
  };

  # Без watchdog: меньше фоновых пробуждений CPU (на ноутбуке он не нужен)
  boot.kernelParams = [
    "nowatchdog"
    "nmi_watchdog=0"
    # Ядро CachyOS включает zswap по умолчанию; поверх zram это двойное
    # сжатие вытесняемых страниц и лишняя работа CPU
    "zswap.enabled=0"
  ];

  # Журнал systemd не больше 200 МБ
  services.journald.settings.Journal.SystemMaxUse = "200M";

  # ─── Сеть ───
  # LLMNR не используется в этой сети и только расширяет поверхность атаки.
  # mDNS оставляем: он нужен LocalSend и обнаружению принтеров.
  services.resolved.settings.Resolve.LLMNR = false;

  # ─── Планировщик ───
  # sched_ext планировщик — отзывчивость под нагрузкой.
  # В свежей nixpkgs services.scx переименован в scx-loader; режим Auto у lavd
  # сам подстраивается под профиль питания (бывший --autopower).
  services.scx-loader = {
    enable = true;
    config = {
      default_sched = "scx_lavd";
      default_mode = "Auto";
    };
  };
}
