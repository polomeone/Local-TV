# Олень.ТВ — Local IPTV Broadcast & Archival Transcoding Pipeline

[English](#english) | [Русский](#русский)

---

## English

A 24/7 local IPTV broadcasting system and offline media transcoding pipeline built with POSIX Shell (`sh`), `Bash`, `FFmpeg`, `FFprobe`, and `ImageMagick`.

### Background & Resource Footprint

* **Why Custom Scripts Instead of Docker:** This started with a simple goal—to run a local TV channel. At the time, the only available setup was **ImmortalWrt** running on a **Xeon LGA 1155 (8C/16T)** with tight disk space limits, while the goal was to fit a large library of series onto it. That led to lightweight POSIX `sh` scripts, `720p` streams, and offline `H.265` compression instead of deploying ready-made Docker IPTV suites. Later on, loudness normalization, automatic intro/outro trimming, and structured on-air breaks were added.
* **Channels as Presets:** The five `run_*.sh` daemons are meant to work as reusable broadcast presets for different programming styles that can be adapted to any local library.
* **Hardware & Actual Load:** All 5 channels currently run 24/7 locally inside an **ImmortalWrt** VM on **Proxmox** (**4 vCPU / 6 GB RAM** allocated on a **Ryzen 5 4600G / 32 GB RAM** host). CPU load inside the 4 vCPU / 6 GB VM:
  * **SyFy** (heavier `x264` encoding parameters): **up to 20% CPU**
  * **Other channels:** **up to 12% CPU**

### Architecture & Resource Split

The broadcast node runs on **Proxmox** inside an **ImmortalWrt** (OpenWrt-based) router VM that manages network routing and streams 5 independent TV channels over local `UDP MPEG-TS` (`127.0.0.1:12345–12350`):

1. **Offline Archival Compression (`encode/encode.sh`):** Because storage capacity on the broadcast node is limited, source libraries are pre-compressed into **H.265 10-bit (`libx265`)** with 2-pass **EBU R128** loudness normalization, automatic black-bar cropping, forced subtitle burn-in, and intro/outro trimming.
2. **Real-Time Broadcast Daemons (`broadcast/run_*.sh`):** Lightweight POSIX `sh` daemons stream playlists in real time (`ffmpeg -re`) using CBR-constrained `H.264` (`superfast`/`veryfast` with `VBV` rate control and `Closed GOP`) and asynchronously render on-air graphics via `ImageMagick`.

#### Disk vs. CPU Optimization Strategy
- **`Mult` & `Old` channels:** Pre-encoded strictly to `1280x720` (`16:9` with padding) by `encode.sh` (`mult` and `old` presets). Their broadcast scripts (`run_mult.sh`, `run_old.sh`) stream frames directly without runtime rescaling or padding overhead.
- **`SyFy` & `All` channels:** Pre-encoded with top/bottom black bars cropped (`syfy` and `universal` presets) to save disk space; `run_syfy.sh` and `run_all.sh` scale and pad the picture to `720p` on the fly during broadcast.

### Repository Structure

```text
Local-TV/
├── README.md
├── encode.sh            # Interactive & CLI H.265 10-bit archival transcoder (5 presets)
├── run_syfy.sh          # SyFy channel daemon (UDP :12345)
├── run_all.sh           # All channel daemon (UDP :12346)
├── run_mult.sh          # Mult animation channel daemon (UDP :12347)
├── run_music.sh         # Music channel daemon (UDP :12348)
└── run_old.sh           # Old pre-1990s cinema daemon (UDP :12350)
```

### Offline Media Preparation (`encode/encode.sh`)

Consolidates 5 channel-specific transcoding profiles into a single script with interactive selection or CLI arguments (`./encode.sh [preset] [cut_start] [cut_end]`).

| Preset | Video (`libx265` 10-bit) | Geometry & Filters | Audio (`AAC` 48kHz) | Output |
|---|---|---|---|---|
| **`1` / `syfy`** | `CRF 21`, `slow`, VBV `1900k/5700k` | 4-point vertical `cropdetect`, keeps cropped height | Russian track auto-select, `5.1/7.1 → Stereo` downmix, `-16 LUFS` 2-pass, `192k` | `ready/` |
| **`2` / `universal`** | `CRF 22`, `slow`, `no-sao=1:aq-mode=3` | 4-point vertical `cropdetect`, keeps cropped height | Russian track auto-select, `5.1/7.1 → Stereo` downmix, `-16 LUFS` 2-pass, `192k` | `ready/` |
| **`3` / `old`** | `CRF 23`, `medium`, `sao=1:aq-mode=1` | `bwdif` deinterlace, 5-point 4-side `cropdetect`, strict `1280x720` pad | Russian track auto-select, `5.1/7.1 → Stereo` downmix, `-16 LUFS` 2-pass, `192k` | `ready/` |
| **`4` / `mult`** | `CRF 23`, `slow`, `-tune animation` | 5-point vertical `cropdetect`, strict `1280x720` pad (`16:9`) | Russian track auto-select, `-16 LUFS` 2-pass, `192k` | `ready/` |
| **`5` / `music`** | `CRF 20`, `slow`, `no-open-gop=1` | Forced `25 fps`, strict `1280x720` pad (`16:9`), skips existing | `-14 LUFS` 2-pass (`highpass=30Hz`, `LRA=9`), `320k` | `ready_music/` |

- **Subtitle Burn-In & Sync:** Detects external `.srt`/`.ass` forced/signs tracks (with automatic `UTF-8` / `cp1251` encoding detection via `uchardet`/`file` in `mult`) or embedded `forced` subtitle streams, shifting `PTS` timestamps when intro trimming (`cut_start`) is applied.
- **Fades:** Applies `1.5s` fade-out at the end of every file and `1.5s` fade-in when `cut_start > 0` (both fades are always applied in `music`).

### Broadcast Channels & Programming Logic (`broadcast/`)

| Channel | Script | UDP Port | Scheduling & Playlist Generation (`awk`) |
|---|---|---|---|
| **SyFy** | `run_syfy.sh` | `12345` | Shuffles Sci-Fi series titles while preserving strict episode order within each season |
| **All** | `run_all.sh` | `12346` | Structured programming grid: `1 Series Season → 2 Movies → 1 Comedy Season` |
| **Mult** | `run_mult.sh` | `12347` | Chronological season rotation across animation shows (`-tune animation`, `2500k` CBR) |
| **Music** | `run_music.sh` | `12348` | Time/day grid: `22:00–00:00` 90s/00s retro; Weekends non-stop live concerts; Every 3h (`00, 03, 06...`) new releases block (`Temp`, falls back to main Metal pool); Weekday Metal rotation |
| **Old** | `run_old.sh` | `12350` | Pre-1990s cinema library shuffled via Fisher-Yates algorithm |

#### Intermission & On-Air Graphics Flow
Between main programs (or every 3–5 clips / after a concert on `Music`), the daemons assemble structured TV breaks:
1. **Bumpers (`Bumpers/`):** Random station idents played on break entry and exit.
2. **Dynamic Infobar (`12–13s`):** Rendered asynchronously in the background via `ImageMagick` while the main video plays, displaying the next title, local weather (`wttr.in`), live crypto prices (`BTC`, `ETH`, `SOL`, `TON` via Binance API) or daily holidays (`calend.online` on `Old`), and node uptime.
3. **Trailers & Short-Form Segments:** Title announcement cards (`6s`) + trailers (`SyFy`, `Mult`) and themed comedy shorts (`Минутка Мульт-Юмора` on `All`, `Минутка Робоцыпа` on `Mult`) with live CPU/RAM/load telemetry footers.
4. **Ad Breaks:** Station ad slate (`6s`) followed by 3 randomized spots from `Ads/`.
5. **"Up Next" Card (`6s`):** Generated in the background using episode/movie artwork (`XArt/`) or channel wallpapers.

#### Daemon Reliability (OpenWrt / ImmortalWrt)
- Written in pure POSIX `sh` + `awk` (`ash` compatible).
- **Zero disk wear for logs:** Logs are written to `tmpfs` (`/tmp/olentv_*.log`) and trimmed to 2,000 lines per cycle.
- **Crash & reboot persistence:** Atomic `mkdir` lock directories, `trap` cleanup of `/tmp` artifacts, persistent playlist queues (`*_order.txt` / `*_pos.txt`), and live JSON metadata output (`/www/status_*.json`) for web players.

### Setup & Usage

1. **Transcode media library:**
   ```bash
   cd /path/to/raw_videos
   ./encode.sh              # Interactive menu (preset + start/end trim in seconds)
   ./encode.sh syfy 121 1   # Direct CLI call: preset, cut_start, cut_end
   ```
2. **Configure broadcast paths:** Edit the header variables in `broadcast/run_*.sh` (`MEDIA_DIR`, `TV_DATA_DIR`, `WEATHER_CITY`, `LOCATION_TEXT`, `NODE_NAME`).
3. **Prepare `TV_DATA_DIR` assets (`/mnt/tv` by default):**
   - `logo.png` — Channel watermark overlay (`W-w-20:20` or `W-w-30:30`).
   - `Bumpers/`, `Ads/`, `Trailers/`, `Wallpapers/`, `Bump2/` — Channel subfolders (`SyFy`, `All`, `Mult`, `Old`).
   - `icons/` — Weather (`w_sun.png`, `w_cloud.png`, `w_rain.png`, `w_snow.png`) and ticker icons (`btc.png`, `eth.png`, `sol.png`, `ton.png`).
4. **Start channels:**
   ```sh
   /path/to/broadcast/run_syfy.sh &
   ```
   Receive the local `MPEG-TS` streams via `udpxy`, `tvheadend`, `astra`, or directly in VLC/MPV at `udp://@127.0.0.1:12345` (`12346`, `12347`, `12348`, `12350`).

### Requirements
- **Encoding (`encode.sh`):** `bash`, `ffmpeg` (`libx265`, `libass`), `ffprobe`, `awk`, `uchardet` (optional, for subtitle charset detection).
- **Broadcast (`run_*.sh`):** POSIX `sh`, `ffmpeg` (`libx264`), `imagemagick` (`magick`), `curl`, `awk`.

---

## Русский

Система круглосуточного локального IPTV-вещания и офлайн-подготовки медиатеки на базе POSIX Shell (`sh`), `Bash`, `FFmpeg`, `FFprobe` и `ImageMagick`.

### Предыстория и реальная нагрузка

* **Зачем это сделано и почему без Docker:** Изначально захотелось сделать локальный ТВ-канал. В тот момент крутился только **ImmortalWrt** на **Xeon LGA 1155 (8/16)**, плюс были ограничения по дискам, а сериалов хотелось запихать много. Отсюда и такое решение — лёгкие скрипты на `sh`, разрешение `720p` и предварительное сжатие в `H.265` вместо использования готовых программ в Docker для локального ТВ. Впоследствии захотелось в том числе выровнять громкость звука, срезать заставки с титрами и добавить межпрограммные блоки.
* **Каналы как пресеты:** Сами каналы (`run_*.sh`) — это скорее готовые пресеты логики вещания для использования и адаптации под свои задачи.
* **Железо и нагрузка:** Сейчас локально крутятся 5 каналов в виртуалке **ImmortalWrt** на **Proxmox** (выделено **4 CPU / 6 GB RAM** на хосте с **Ryzen 5 4600G / 32 GB RAM**). Нагрузка внутри виртуалки `4/6`:
  * канал **SyFy** (там более тяжёлый пресет) — **до 20% CPU**;
  * остальные каналы — **до 12% CPU**.

### Архитектура и распределение ресурсов

Вещательный узел развёрнут на **Proxmox** внутри **ImmortalWrt** (форк OpenWrt), который управляет маршрутизацией сети и одновременно раздаёт 5 независимых ТВ-каналов по локальному `UDP MPEG-TS` (`127.0.0.1:12345–12350`):

1. **Офлайн-сжатие библиотеки (`encode/encode.sh`):** из-за ограниченного объёма дисков исходники предварительно сжимаются в **H.265 10-bit (`libx265`)** с 2-проходной нормализацией громкости по **EBU R128**, автокропом чёрных полос, вшиванием форсированных субтитров и обрезкой заставок/титров.
2. **Эфирные демоны (`broadcast/run_*.sh`):** лёгкие скрипты на POSIX `sh` в реальном времени (`ffmpeg -re`) транслируют плейлисты в `H.264` (`superfast`/`veryfast` с контролем битрейта `VBV` и `Closed GOP`) и в фоне рендерят эфирные плашки через `ImageMagick`.

#### Балансировка «диск ↔ CPU»
- **Каналы `Mult` и `Old`:** сжимаются строго в размер `1280x720` (`16:9` с паддингом) в `encode.sh` (пресеты `mult` и `old`). Эфирные скрипты `run_mult.sh` и `run_old.sh` отдают поток напрямую без рескейла и паддинга на лету.
- **Каналы `SyFy` и `All`:** при сжатии (пресеты `syfy` и `universal`) срезаются чёрные полосы сверху и снизу ради экономии места на диске, а подгонку кадра под `720p` выполняют сами скрипты вещания (`run_syfy.sh`, `run_all.sh`) при сборке эфира.

### Структура репозитория

```text
Local-TV/
├── README.md
├── encode.sh            # Интерактивный и CLI-кодировщик H.265 10-bit (5 пресетов)
├── run_syfy.sh          # Демон канала SyFy (UDP :12345)
├── run_all.sh           # Демон канала All (UDP :12346)
├── run_mult.sh          # Демон мульт-канала Mult (UDP :12347)
├── run_music.sh         # Демон музыкального канала Music (UDP :12348)
└── run_old.sh           # Демон ретро-канала Old до 1990 г. (UDP :12350)
```

### Подготовка медиатеки (`encode/encode.sh`)

Объединяет 5 профилей сжатия в одном скрипте с интерактивным меню или запуском через аргументы (`./encode.sh [пресет] [срез_старт] [срез_конец]`).

| Пресет | Видео (`libx265` 10-bit) | Геометрия и фильтры | Звук (`AAC` 48kHz) | Вывод |
|---|---|---|---|---|
| **`1` / `syfy`** | `CRF 21`, `slow`, VBV `1900k/5700k` | 4-точечный кроп верх/низ, сохранение обрезанной высоты | Выбор русской дорожки, даунмикс `5.1/7.1 → Stereo`, `-16 LUFS` 2-pass, `192k` | `ready/` |
| **`2` / `universal`** | `CRF 22`, `slow`, `no-sao=1:aq-mode=3` | 4-точечный кроп верх/низ, сохранение обрезанной высоты | Выбор русской дорожки, даунмикс `5.1/7.1 → Stereo`, `-16 LUFS` 2-pass, `192k` | `ready/` |
| **`3` / `old`** | `CRF 23`, `medium`, `sao=1:aq-mode=1` | Деинтерлейс `bwdif`, 5-точечный кроп по 4 сторонам, строгий паддинг `1280x720` | Выбор русской дорожки, даунмикс `5.1/7.1 → Stereo`, `-16 LUFS` 2-pass, `192k` | `ready/` |
| **`4` / `mult`** | `CRF 23`, `slow`, `-tune animation` | 5-точечный кроп верх/низ, строгий паддинг `1280x720` (`16:9`) | Выбор русской дорожки, `-16 LUFS` 2-pass, `192k` | `ready/` |
| **`5` / `music`** | `CRF 20`, `slow`, `no-open-gop=1` | Фиксированные `25 fps`, строгий паддинг `1280x720` (`16:9`), пропуск готовых | `-14 LUFS` 2-pass (`highpass=30Hz`, `LRA=9`), `320k` | `ready_music/` |

- **Вшивание субтитров и синхронизация:** скрипт ищет внешние `.srt`/`.ass` (`forced`/`signs`, в пресете `mult` с автоопределением кодировки `UTF-8` / `cp1251` через `uchardet`/`file`) либо встроенные `forced`-дорожки и сдвигает таймкоды `PTS` при обрезке начала видео (`cut_start`).
- **Фейды:** в конце каждого файла добавляется плавное затухание `1.5с`; в начале — плавное появление `1.5с` при заданной обрезке старта (в `music` оба фейда ставятся всегда).

### Эфирные каналы и логика вещания (`broadcast/`)

| Канал | Скрипт | UDP-порт | Сетка и генерация плейлиста (`awk`) |
|---|---|---|---|
| **SyFy** | `run_syfy.sh` | `12345` | Перемешивает Sci-Fi сериалы, сохраняя строгий порядок серий внутри сезона |
| **All** | `run_all.sh` | `12346` | Сетка по расписанию: `1 сезон сериала → 2 фильма → 1 сезон комедии` |
| **Mult** | `run_mult.sh` | `12347` | Чередование мультсериалов с сохранением порядка сезонов и серий (`-tune animation`, `2500k` CBR) |
| **Music** | `run_music.sh` | `12348` | Сетка по часам и дням: `22:00–00:00` ретро 90-х/00-х; выходные — живые концерты нон-стоп; каждые 3 часа (`00, 03, 06...`) блок новинок (`Temp` с откатом на основной каталог); по будням — Metal-ротация |
| **Old** | `run_old.sh` | `12350` | Ретро-кино до 1990 года со случайным перемешиванием по алгоритму Фишера — Йетса |

#### Межпрограммные блоки и динамическая графика
Между передачами (или каждые 3–5 клипов / после концерта на `Music`) скрипты собирают полноценные эфирные паузы:
1. **Отбивки (`Bumpers/`):** случайные заставки канала на вход и выход из паузы.
2. **Информер (`12–13с`):** рендерится в фоне через `ImageMagick` параллельно с показом видео, чтобы не рвать поток. Выводит название следующей передачи, погоду (`wttr.in`), курсы криптовалют (`BTC`, `ETH`, `SOL`, `TON` с Binance API) или праздник дня (`calend.online` на канале `Old`) и аптайм ноды.
3. **Трейлеры и рубрики:** плашка анонса (`6с`) + трейлер (`SyFy`, `Mult`) и короткометражные вставки (`Минутка Мульт-Юмора` на `All`, `Минутка Робоцыпа` на `Mult`) с телеметрией CPU, RAM и нагрузки в подвале.
4. **Рекламный блок:** заставка (`6с`) и 3 случайных ролика из `Ads/`.
5. **Плашка «Далее в эфире» (`6с`):** собирается в фоне на базе артов из папки `XArt/` рядом с файлом или общих обоев канала.

#### Надёжность в среде OpenWrt / ImmortalWrt
- Написано на чистом POSIX `sh` + `awk` (совместимо с `ash`).
- **Защита дисков от износа:** логи пишутся в `tmpfs` (`/tmp/olentv_*.log`) и обрезаются до 2000 строк на каждом цикле.
- **Устойчивость к сбоям и перезагрузкам:** блокировка дублей через атомарный `mkdir`, очистка временных файлов в `/tmp` по `trap`, сохранение текущего плейлиста и позиции (`*_order.txt`, `*_pos.txt`), а также выгрузка статуса эфира в `/www/status_*.json` для веб-интерфейса.

### Запуск и настройка

1. **Сжатие исходников:**
   ```bash
   cd /path/to/raw_videos
   ./encode.sh              # Интерактивное меню (пресет + обрезка начала/конца в секундах)
   ./encode.sh syfy 121 1   # Прямой запуск: пресет, срез_старт, срез_конец
   ```
2. **Настройка путей вещания:** укажите свои точки монтирования и параметры информера в шапке `broadcast/run_*.sh` (`MEDIA_DIR`, `TV_DATA_DIR`, `WEATHER_CITY`, `LOCATION_TEXT`, `NODE_NAME`).
3. **Подготовка служебных папок в `TV_DATA_DIR` (по умолчанию `/mnt/tv`):**
   - `logo.png` — логотип канала поверх видео.
   - `Bumpers/`, `Ads/`, `Trailers/`, `Wallpapers/`, `Bump2/` — подпапки по каналам (`SyFy`, `All`, `Mult`, `Old`).
   - `icons/` — иконки погоды (`w_sun.png`, `w_cloud.png`, `w_rain.png`, `w_snow.png`) и монет (`btc.png`, `eth.png`, `sol.png`, `ton.png`).
4. **Запуск каналов:**
   ```sh
   /path/to/broadcast/run_syfy.sh &
   ```
   Локальные потоки `MPEG-TS` принимаются через `udpxy`, `tvheadend`, `astra` или напрямую в плеере по адресам `udp://@127.0.0.1:12345` (`12346`, `12347`, `12348`, `12350`).

### Зависимости
- **Для сжатия (`encode.sh`):** `bash`, `ffmpeg` (`libx265`, `libass`), `ffprobe`, `awk`, `uchardet` (опционально, для определения кодировки субтитров).
- **Для вещания (`run_*.sh`):** POSIX `sh`, `ffmpeg` (`libx264`), `imagemagick` (`magick`), `curl`, `awk`.
