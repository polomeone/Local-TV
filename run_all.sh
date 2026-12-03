#!/bin/sh
export LC_ALL=C.UTF-8
export LANG=C.UTF-8

# === НАСТРОЙКИ КАНАЛА ALL ===
UDP_PORT="12346"
LOCKDIR="/tmp/all_script.lock"

# Базовые пути (измените под свои точки монтирования)
MEDIA_DIR="/mnt/media"
COMEDY_MEDIA_DIR="/mnt/media"
TV_DATA_DIR="/mnt/tv"

# Папки контента
DIR_SERIAL="${MEDIA_DIR}/All/Serial"
DIR_FILM="${MEDIA_DIR}/All/Film"
DIR_COMEDY="${COMEDY_MEDIA_DIR}/All/Comedy"

# Служебные папки и межпрограммка
BUMP_DIR="${TV_DATA_DIR}/Bumpers/All"
ADS_DIR="${TV_DATA_DIR}/Ads"
WALL_DIR="${TV_DATA_DIR}/Wallpapers/All"
MULT_JOKES_DIR="${TV_DATA_DIR}/Bump2/All"
ICONS_DIR="${TV_DATA_DIR}/icons"
FONT="/usr/share/fonts/ttf-dejavu/DejaVuSans.ttf"
LOGO="${TV_DATA_DIR}/logo.png"

# Параметры информера и телеметрии
WEATHER_CITY="Saint_Petersburg"
LOCATION_TEXT="ЛОКАЦИЯ: Local Region"
RADAR_TEXT="ГЕОПРИВЯЗКА: LOCAL RADAR // СТАТУС: В НОРМЕ"
NODE_NAME="IMMORTALWRT"
HW_SPEC="LOCAL NODE"

# Логи и статусы (в RAM)
LOG_FILE="/tmp/olentv_all.log"
STATUS_FILE="/www/status_all.json"
PLAYLIST_FILE="${TV_DATA_DIR}/all_order.txt"
POS_FILE="${TV_DATA_DIR}/all_pos.txt"

# Параметры потока (стабильный H.264 Superfast)
STREAM_OUT="-sws_flags bicubic -vsync cfr -r 25 -threads 2 \
-c:v libx264 -preset superfast \
-pix_fmt yuv420p \
-aspect 16:9 \
-x264-params sar=1/1:deblock=1:1:cabac=1:aq-mode=2:aq-strength=1.0:rc-lookahead=10 \
-b:v 3500k -maxrate 4500k -bufsize 7000k \
-g 50 -keyint_min 50 -sc_threshold 0 \
-color_primaries bt709 -color_trc bt709 -colorspace bt709 -color_range tv \
-c:a aac -b:a 192k -ar 48000 -ac 2 -af aresample=async=1000 \
-f mpegts udp://127.0.0.1:${UDP_PORT}?pkt_size=1316&buffer_size=2000000"

# Математика паддинга
VF_PAD="scale=1280:720:force_original_aspect_ratio=decrease,pad=1280:720:(ow-iw)/2:(oh-ih)/2,format=yuv420p"

mkdir -p "$TV_DATA_DIR" "$WALL_DIR" "$MULT_JOKES_DIR"

if ! mkdir "$LOCKDIR" 2>/dev/null; then
    exit 1
fi
trap 'rm -rf "$LOCKDIR" /tmp/info_all_screen.png /tmp/all_now_playing_card.png; exit' INT TERM EXIT

# --- 1. ФОНОВЫЙ ИНФОРМЕР ---
prepare_infobar() {
    NEXT_FILE="$1"
    NEXT_NAME=$(basename "$NEXT_FILE" | sed 's/\.[^.]*$//' | tr -d '"' | cut -c 1-40)

    W_RAW=$(curl -s -m 2 "wttr.in/${WEATHER_CITY}?format=%t|%C|%w|%h|%P" 2>/dev/null)
    TEMP=$(echo "$W_RAW" | cut -d'|' -f1 | tr -d ' ')
    COND=$(echo "$W_RAW" | cut -d'|' -f2)
    WIND=$(echo "$W_RAW" | cut -d'|' -f3)
    HUMI=$(echo "$W_RAW" | cut -d'|' -f4)
    PRES=$(echo "$W_RAW" | cut -d'|' -f5)

    [ -z "$TEMP" ] && TEMP="+18°C"
    [ -z "$COND" ] && COND="Облачно с прояснениями"
    [ -z "$WIND" ] && WIND="3.5 м/с"
    [ -z "$HUMI" ] && HUMI="68%"
    [ -z "$PRES" ] && PRES="760 мм"

    W_ICON="$ICONS_DIR/w_cloud.png"
    case "$COND" in
        *Солнеч*|*Ясно*|*Clear*|*Sunny*) W_ICON="$ICONS_DIR/w_sun.png" ;;
        *Дожд*|*Ливен*|*Rain*|*Shower*) W_ICON="$ICONS_DIR/w_rain.png" ;;
        *Снег*|*Snow*) W_ICON="$ICONS_DIR/w_snow.png" ;;
    esac
    [ ! -f "$W_ICON" ] && W_ICON="$ICONS_DIR/w_cloud.png"

    BTC_PRICE=$(curl -s -m 2 "https://api.binance.com/api/v3/ticker/price?symbol=BTCUSDT" 2>/dev/null | grep -o '"price":"[0-9]*' | cut -d'"' -f4)
    ETH_PRICE=$(curl -s -m 2 "https://api.binance.com/api/v3/ticker/price?symbol=ETHUSDT" 2>/dev/null | grep -o '"price":"[0-9]*' | cut -d'"' -f4)
    SOL_PRICE=$(curl -s -m 2 "https://api.binance.com/api/v3/ticker/price?symbol=SOLUSDT" 2>/dev/null | grep -o '"price":"[0-9]*' | cut -d'"' -f4)
    TON_PRICE=$(curl -s -m 2 "https://api.binance.com/api/v3/ticker/price?symbol=TONUSDT" 2>/dev/null | grep -o '"price":"[0-9]*\.[0-9][0-9]' | head -n1 | cut -d'"' -f4)

    [ -z "$BTC_PRICE" ] && BTC_PRICE="64,250"
    [ -z "$ETH_PRICE" ] && ETH_PRICE="3,420"
    [ -z "$SOL_PRICE" ] && SOL_PRICE="148.80"
    [ -z "$TON_PRICE" ] && TON_PRICE="5.65"

    UPTIME_SEC=$(awk '{print int($1)}' /proc/uptime 2>/dev/null)
    [ -z "$UPTIME_SEC" ] && UPTIME_SEC=0
    DAYS=$((UPTIME_SEC / 86400))
    HOURS=$(( (UPTIME_SEC % 86400) / 3600 ))
    MINS=$(( (UPTIME_SEC % 3600) / 60 ))
    UPTIME_TEXT="${DAYS}d ${HOURS}h ${MINS}m"

    echo "{\"title\": \"Информер: $NEXT_NAME\", \"quote\": \"BTC: \$$BTC_PRICE | ETH: \$$ETH_PRICE | $TEMP\"}" > "$STATUS_FILE.infobar"

    RAND_BG=$(find "$WALL_DIR" -type f \( -name "*.jpg" -o -name "*.png" -o -name "*.jpeg" \) 2>/dev/null | awk -v seed="$$$(date +%s)" 'BEGIN{srand(seed)} {a[NR]=$0} END{if (NR>0) print a[int(rand()*NR)+1]}')
    [ ! -f "$RAND_BG" ] && RAND_BG="xc:#0a0e17"

    magick "$RAND_BG" -resize 1280x720^ -gravity center -extent 1280x720 \
      -gravity NorthWest \
      -fill "rgba(10, 14, 23, 0.82)" -draw "rectangle 0,0 1280,720" \
      -font "$FONT" \
      \
      -fill "#38bdf8" -pointsize 18 -annotate +80+34 "ОЛЕНЬ.ТВ ALL // КИНО И СЕРИАЛЫ" \
      -stroke none -fill "rgba(56, 189, 248, 0.7)" -draw "rectangle 80,48 1200,50" \
      \
      -fill "#94a3b8" -pointsize 13 -annotate +80+80 "ДАЛЕЕ В ЭФИРЕ" \
      -fill "#ffffff" -pointsize 26 -annotate +80+112 "$NEXT_NAME" \
      \
      -fill "rgba(15, 23, 42, 0.88)" -stroke "rgba(56, 189, 248, 0.35)" -strokewidth 1.5 \
      -draw "roundrectangle 80,145 620,580 16,16" \
      -draw "roundrectangle 660,145 1200,580 16,16" \
      \
      -stroke none \
      -fill "rgba(56, 189, 248, 0.15)" -draw "roundrectangle 95,160 320,188 6,6" \
      -fill "#38bdf8" -pointsize 12 -annotate +110+179 "ПОГОДА / МЕТЕОСВОДКА" \
      -fill "rgba(255, 255, 255, 0.08)" -draw "rectangle 95,198 605,200" \
      \
      -fill "#f8fafc" -pointsize 46 -annotate +215+260 "$TEMP" \
      -fill "#38bdf8" -pointsize 16 -annotate +215+308 "$COND" \
      -fill "#94a3b8" -pointsize 13 -annotate +105+360 "ВЕТЕР: $WIND     ВЛАЖНОСТЬ: $HUMI" \
      -fill "#94a3b8" -pointsize 13 -annotate +105+388 "ДАВЛЕНИЕ: $PRES       ОСАДКИ: Без осадков" \
      \
      -fill "rgba(15, 23, 42, 0.9)" -stroke "rgba(245, 158, 11, 0.4)" -strokewidth 1 \
      -draw "roundrectangle 95,430 605,555 10,10" \
      -stroke none \
      -fill "#fbbf24" -pointsize 14 -annotate +115+465 "$LOCATION_TEXT" \
      -fill "#64748b" -pointsize 12 -annotate +115+495 "$RADAR_TEXT" \
      -fill "#10b981" -pointsize 12 -annotate +115+525 "КОМФОРТ: +17°C (Умеренно тепло)" \
      \
      -fill "rgba(16, 185, 129, 0.15)" -draw "roundrectangle 675,160 890,188 6,6" \
      -fill "#10b981" -pointsize 12 -annotate +690+179 "MARKET / КРИПТОВАЛЮТЫ" \
      -fill "rgba(255, 255, 255, 0.08)" -draw "rectangle 675,198 1185,200" \
      \
      -fill "rgba(15, 23, 42, 0.6)" -draw "roundrectangle 675,215 1185,285 8,8" \
      -fill "#ffffff" -pointsize 16 -annotate +745+257 "BITCOIN (BTC)" \
      -fill "#10b981" -pointsize 20 -annotate +950+257 "\$$BTC_PRICE" \
      \
      -fill "rgba(15, 23, 42, 0.6)" -draw "roundrectangle 675,300 1185,370 8,8" \
      -fill "#ffffff" -pointsize 16 -annotate +745+342 "ETHEREUM (ETH)" \
      -fill "#38bdf8" -pointsize 20 -annotate +950+342 "\$$ETH_PRICE" \
      \
      -fill "rgba(15, 23, 42, 0.6)" -draw "roundrectangle 675,385 1185,455 8,8" \
      -fill "#ffffff" -pointsize 16 -annotate +745+427 "SOLANA (SOL)" \
      -fill "#a855f7" -pointsize 20 -annotate +950+427 "\$$SOL_PRICE" \
      \
      -fill "rgba(15, 23, 42, 0.6)" -draw "roundrectangle 675,470 1185,540 8,8" \
      -fill "#ffffff" -pointsize 16 -annotate +745+512 "TONCOIN (TON)" \
      -fill "#00f3ff" -pointsize 20 -annotate +950+512 "\$$TON_PRICE" \
      \
      -fill "#64748b" -pointsize 13 -annotate +80+635 "NODE: ${NODE_NAME} // UPTIME: ${UPTIME_TEXT} // ${HW_SPEC} // STREAM: 720p // BROADCAST: LIVE" \
      \
      \( "$W_ICON" -resize 75x75 \) -geometry +105+235 -composite \
      \( "$ICONS_DIR/btc.png" -resize 36x36 \) -geometry +690+230 -composite \
      \( "$ICONS_DIR/eth.png" -resize 36x36 \) -geometry +690+315 -composite \
      \( "$ICONS_DIR/sol.png" -resize 36x36 \) -geometry +690+400 -composite \
      \( "$ICONS_DIR/ton.png" -resize 36x36 \) -geometry +690+485 -composite \
      /tmp/info_all_screen.png.tmp && mv /tmp/info_all_screen.png.tmp /tmp/info_all_screen.png
}

# --- 2. ЗАСТАВКА РЕКЛАМЫ (КЭШ В /tmp) ---
ensure_ad_card() {
    [ -f /tmp/all_ad_card.png ] && return 0

    RAND_BG=$(find "$WALL_DIR" -type f \( -name "*.jpg" -o -name "*.png" -o -name "*.jpeg" \) 2>/dev/null | awk -v seed="$$$(date +%s)" 'BEGIN{srand(seed)} {a[NR]=$0} END{if (NR>0) print a[int(rand()*NR)+1]}')
    [ ! -f "$RAND_BG" ] && RAND_BG="xc:#0a0e17"

    magick "$RAND_BG" -resize 1280x720^ -gravity center -extent 1280x720 \
      -gravity NorthWest \
      -fill "rgba(10, 14, 23, 0.85)" -draw "rectangle 0,0 1280,720" \
      -font "$FONT" \
      \
      -fill "rgba(15, 23, 42, 0.90)" -stroke "rgba(245, 158, 11, 0.4)" -strokewidth 2 \
      -draw "roundrectangle 160,160 1120,560 20,20" \
      \
      -stroke none \
      -fill "rgba(245, 158, 11, 0.15)" -draw "roundrectangle 190,190 440,225 8,8" \
      -fill "#fbbf24" -pointsize 15 -annotate +210+214 "РЕКЛАМНЫЙ БЛОК" \
      \
      -fill "rgba(255, 255, 255, 0.1)" -draw "rectangle 190,240 1090,242" \
      \
      -fill "#ffffff" -pointsize 38 -annotate +190+350 "Реклама хлама!" \
      -fill "#94a3b8" -pointsize 18 -annotate +190+400 "ЭФИР ПРОДОЛЖИТСЯ ЧЕРЕЗ НЕСКОЛЬКО МИНУТ" \
      \
      -fill "#64748b" -pointsize 14 -annotate +190+525 "ALL BROADCAST // ОСТАВАЙТЕСЬ С НАМИ" \
      /tmp/all_ad_card.png
}

# --- 3. МИНУТКА МУЛЬТ-ЮМОРА (КЭШ В /tmp) ---
ensure_mult_card() {
    [ -f /tmp/all_mult_card.png ] && return 0

    UPTIME_SEC=$(awk '{print int($1)}' /proc/uptime 2>/dev/null)
    [ -z "$UPTIME_SEC" ] && UPTIME_SEC=0
    DAYS=$((UPTIME_SEC / 86400))
    HOURS=$(( (UPTIME_SEC % 86400) / 3600 ))
    MINS=$(( (UPTIME_SEC % 3600) / 60 ))
    UPTIME_TEXT="${DAYS}d ${HOURS}h ${MINS}m"

    LOAD_AVG=$(cut -d ' ' -f 1-3 /proc/loadavg 2>/dev/null)
    [ -z "$LOAD_AVG" ] && LOAD_AVG="0.15 0.10 0.05"

    CPU_TEMP=""
    if [ -f /sys/class/thermal/thermal_zone0/temp ]; then
        CPU_TEMP="$(awk '{printf "%.1f°C", $1/1000}' /sys/class/thermal/thermal_zone0/temp 2>/dev/null)"
    fi
    [ -z "$CPU_TEMP" ] && CPU_TEMP="42.0°C"

    RAM_USED=$(free -h 2>/dev/null | awk '/Mem:/ {print $3}')
    RAM_TOTAL=$(free -h 2>/dev/null | awk '/Mem:/ {print $2}')
    [ -z "$RAM_USED" ] && RAM_INFO="1.2G / 8G" || RAM_INFO="$RAM_USED / $RAM_TOTAL"

    HW_TEXT="NODE: ${NODE_NAME} // UPTIME: ${UPTIME_TEXT} // LOAD: ${LOAD_AVG} // CPU: ${CPU_TEMP} // RAM: ${RAM_INFO}"

    RAND_BG=$(find "$WALL_DIR" -type f \( -name "*.jpg" -o -name "*.png" -o -name "*.jpeg" \) 2>/dev/null | awk -v seed="$$$(date +%s)" 'BEGIN{srand(seed)} {a[NR]=$0} END{if (NR>0) print a[int(rand()*NR)+1]}')
    [ ! -f "$RAND_BG" ] && RAND_BG="xc:#0a0e17"

    magick "$RAND_BG" -resize 1280x720^ -gravity center -extent 1280x720 \
      -gravity NorthWest -font "$FONT" \
      \
      -fill "rgba(10, 14, 23, 0.88)" -stroke "rgba(245, 158, 11, 0.7)" -strokewidth 1.5 \
      -draw "roundrectangle 240,40 1040,165 14,14" \
      -stroke none \
      -fill "#fbbf24" -pointsize 14 -annotate +270+75 "СПЕЦИАЛЬНАЯ РУБРИКА // КОРОТКИЙ МЕТР" \
      -fill "rgba(255, 255, 255, 0.15)" -draw "rectangle 270,88 1010,90" \
      -fill "#ffffff" -pointsize 28 -annotate +270+135 "МИНУТКА МУЛЬТ-ЮМОРА" \
      \
      -fill "rgba(0, 0, 0, 0.85)" -draw "rectangle 0,685 1280,720" \
      -fill "#94a3b8" -pointsize 13 -annotate +50+708 "$HW_TEXT" \
      /tmp/all_mult_card.png
}

# --- 4. ПЛАШКА СЕЙЧАС В ЭФИРЕ / ДАЛЕЕ (В /tmp) ---
prepare_now_playing_card() {
    NEXT_FILE="$1"
    N_NAME=$(basename "$NEXT_FILE" | sed 's/\.[^.]*$//' | tr -d '"' | cut -c 1-45)
    PARENT_DIR=$(dirname "$NEXT_FILE")

    RAND_XART_BG=""
    if [ -d "$PARENT_DIR/XArt" ]; then
        RAND_XART_BG=$(find "$PARENT_DIR/XArt" -type f \( -iname "*.jpg" -o -iname "*.png" -o -iname "*.jpeg" \) 2>/dev/null | awk -v seed="$$$(date +%s)" 'BEGIN{srand(seed)} {a[NR]=$0} END{if (NR>0) print a[int(rand()*NR)+1]}')
    fi
    if [ -z "$RAND_XART_BG" ] && [ -d "$PARENT_DIR/../XArt" ]; then
        RAND_XART_BG=$(find "$PARENT_DIR/../XArt" -type f \( -iname "*.jpg" -o -iname "*.png" -o -iname "*.jpeg" \) 2>/dev/null | awk -v seed="$$$(date +%s)" 'BEGIN{srand(seed)} {a[NR]=$0} END{if (NR>0) print a[int(rand()*NR)+1]}')
    fi
    if [ -z "$RAND_XART_BG" ] || [ ! -f "$RAND_XART_BG" ]; then
        RAND_XART_BG=$(find "$WALL_DIR" -type f \( -iname "*.jpg" -o -iname "*.png" -o -iname "*.jpeg" \) 2>/dev/null | awk -v seed="$$$(date +%s)" 'BEGIN{srand(seed)} {a[NR]=$0} END{if (NR>0) print a[int(rand()*NR)+1]}')
    fi
    [ ! -f "$RAND_XART_BG" ] && RAND_XART_BG="xc:#0a0e17"

    magick "$RAND_XART_BG" -resize 1280x720^ -gravity center -extent 1280x720 \
      -gravity NorthWest -font "$FONT" \
      \
      -fill "rgba(10, 14, 23, 0.88)" -stroke "rgba(56, 189, 248, 0.7)" -strokewidth 1.5 \
      -draw "roundrectangle 240,40 1040,165 14,14" \
      -stroke none \
      -fill "#38bdf8" -pointsize 14 -annotate +270+75 "СЕЙЧАС В ЭФИРЕ // ДАЛЕЕ" \
      -fill "rgba(255, 255, 255, 0.15)" -draw "rectangle 270,88 1010,90" \
      -fill "#ffffff" -pointsize 26 -annotate +270+135 "$N_NAME" \
      \
      -fill "rgba(0, 0, 0, 0.85)" -draw "rectangle 0,685 1280,720" \
      -fill "#64748b" -pointsize 13 -annotate +50+708 "ALL BROADCAST // ОЛЕНЬ.ТВ LIVE" \
      /tmp/all_now_playing_card.png.tmp && mv /tmp/all_now_playing_card.png.tmp /tmp/all_now_playing_card.png
}

ensure_ad_card &
ensure_mult_card &

# === ФУНКЦИЯ ГЕНЕРАЦИИ ЭФИРНОГО ПЛЕЙЛИСТА (СЕЗОН СЕРИАЛА -> 2 ФИЛЬМА -> СЕЗОН КОМЕДИИ) ===
generate_all_playlist() {
    rm -f "$PLAYLIST_FILE"
    SEED="$(date +%s)$$$(awk '{print $1}' /proc/uptime 2>/dev/null | tr -d .)"

    # 1. Сбор сезонов сериалов (All/Serial)
    TMP_SERIALS="/tmp/serials_pool.txt"
    find "$DIR_SERIAL" -type f \( -name "*.mp4" -o -name "*.mkv" -o -name "*.avi" -o -name "*.ts" \) 2>/dev/null | sort | awk -v seed="$SEED" '
    BEGIN { srand(seed) }
    {
        path = $0; split(path, p, "/"); show = ""
        for (i=1; i<length(p); i++) { if (p[i]=="Serial") { show=p[i+1]; break } }
        if (show == "") show="Show"
        match(path, /[sS][0-9]+/)
        if (RSTART > 0) season = substr(path, RSTART+1, RLENGTH-1) + 0; else season = 1
        key = show SUBSEP season
        if (!(key in seen)) { seen[key]=1; list[++cnt]=key }
        eps[key, ++num_eps[key]] = path
    }
    END {
        for (i=1; i<=cnt; i++) {
            r = int(rand()*cnt)+1; tmp=list[i]; list[i]=list[r]; list[r]=tmp
        }
        for (i=1; i<=cnt; i++) {
            k = list[i]
            for (e=1; e<=num_eps[k]; e++) print eps[k, e]
            print "---SPLIT---"
        }
    }' > "$TMP_SERIALS"

    # 2. Сбор фильмов (All/Film)
    TMP_FILMS="/tmp/films_pool.txt"
    find "$DIR_FILM" -type f \( -name "*.mp4" -o -name "*.mkv" -o -name "*.avi" -o -name "*.ts" \) 2>/dev/null | awk -v seed="$SEED" '
    BEGIN { srand(seed) }
    { print rand() "\t" $0 }' | sort -n | cut -f2- > "$TMP_FILMS"

    # 3. Сбор сезонов комедий (All/Comedy)
    TMP_COMEDY="/tmp/comedy_pool.txt"
    find "$DIR_COMEDY" -type f \( -name "*.mp4" -o -name "*.mkv" -o -name "*.avi" -o -name "*.ts" \) 2>/dev/null | sort | awk -v seed="$SEED" '
    BEGIN { srand(seed) }
    {
        path = $0; split(path, p, "/"); show = ""
        for (i=1; i<length(p); i++) { if (p[i]=="Comedy") { show=p[i+1]; break } }
        if (show == "") show="Show"
        match(path, /[sS][0-9]+/)
        if (RSTART > 0) season = substr(path, RSTART+1, RLENGTH-1) + 0; else season = 1
        key = show SUBSEP season
        if (!(key in seen)) { seen[key]=1; list[++cnt]=key }
        eps[key, ++num_eps[key]] = path
    }
    END {
        for (i=1; i<=cnt; i++) {
            r = int(rand()*cnt)+1; tmp=list[i]; list[i]=list[r]; list[r]=tmp
        }
        for (i=1; i<=cnt; i++) {
            k = list[i]
            for (e=1; e<=num_eps[k]; e++) print eps[k, e]
            print "---SPLIT---"
        }
    }' > "$TMP_COMEDY"

    # Склейка сетки: Сезон сериала -> 2 фильма -> Сезон комедии
    while [ -s "$TMP_SERIALS" ] || [ -s "$TMP_FILMS" ] || [ -s "$TMP_COMEDY" ]; do
        # Сезон сериала
        if [ -s "$TMP_SERIALS" ]; then
            sed -e '/^---SPLIT---$/q' "$TMP_SERIALS" | grep -v '^---SPLIT---$' >> "$PLAYLIST_FILE"
            sed -i -e '1,/^---SPLIT---$/d' "$TMP_SERIALS"
        fi

        # 2 фильма
        if [ -s "$TMP_FILMS" ]; then
            head -n 2 "$TMP_FILMS" >> "$PLAYLIST_FILE"
            sed -i '1,2d' "$TMP_FILMS"
        fi

        # Сезон комедии
        if [ -s "$TMP_COMEDY" ]; then
            sed -e '/^---SPLIT---$/q' "$TMP_COMEDY" | grep -v '^---SPLIT---$' >> "$PLAYLIST_FILE"
            sed -i -e '1,/^---SPLIT---$/d' "$TMP_COMEDY"
        fi
    done

    rm -f "$TMP_SERIALS" "$TMP_FILMS" "$TMP_COMEDY"
    echo "1" > "$POS_FILE"
}

# === ОСНОВНОЙ ЦИКЛ ВЕЩАНИЯ ===
while true; do
    [ -f "$LOG_FILE" ] && tail -n 2000 "$LOG_FILE" > "$LOG_FILE.tmp" 2>/dev/null && mv "$LOG_FILE.tmp" "$LOG_FILE" 2>/dev/null

    if [ ! -f "$PLAYLIST_FILE" ] || [ ! -s "$PLAYLIST_FILE" ]; then
        echo "[$(date)] 🎲 Генерируем плейлист по сетке (Сериал -> 2 Фильма -> Комедия)..." >> "$LOG_FILE"
        generate_all_playlist
    fi

    CURR_POS=$(cat "$POS_FILE" 2>/dev/null)
    [ -z "$CURR_POS" ] && CURR_POS=1
    TOTAL_FILES=$(wc -l < "$PLAYLIST_FILE")

    while [ "$CURR_POS" -le "$TOTAL_FILES" ]; do
        file=$(sed -n "${CURR_POS}p" "$PLAYLIST_FILE")

        if [ ! -f "$file" ]; then
            CURR_POS=$((CURR_POS + 1))
            echo "$CURR_POS" > "$POS_FILE"
            continue
        fi

        NEXT_POS=$((CURR_POS + 1))
        NEXT_FILE=$(sed -n "${NEXT_POS}p" "$PLAYLIST_FILE")
        [ -z "$NEXT_FILE" ] && NEXT_FILE=$(sed -n "1p" "$PLAYLIST_FILE")

        # Фоновый запуск информера и плашки «Далее» прямо во время показа видео
        prepare_infobar "$NEXT_FILE" &
        prepare_now_playing_card "$NEXT_FILE" &

        echo "[$(date)] 🎬 Play All [$CURR_POS/$TOTAL_FILES]: $file" >> "$LOG_FILE"
        SHOW_NAME=$(basename "$file" | tr -d '"')
        echo "{\"title\": \"$SHOW_NAME\", \"quote\": \"Олень.ТВ All // Всё подряд по порядку\"}" > "$STATUS_FILE"

        # Чистый 16:9 без гробов и рамок, логотип четко в верхнем правом углу
        if [ -f "$LOGO" ]; then
            ffmpeg -nostdin -re -err_detect ignore_err -fflags +genpts+igndts+discardcorrupt \
            -i "$file" -i "$LOGO" \
            -filter_complex "[0:v]scale=1280:720,format=yuv420p[bg]; [bg][1:v]overlay=W-w-20:20[v]" \
            -map "[v]" -map 0:a:0? \
            $STREAM_OUT < /dev/null >> "$LOG_FILE" 2>&1
        else
            ffmpeg -nostdin -re -err_detect ignore_err -fflags +genpts+igndts+discardcorrupt \
            -i "$file" \
            -vf "scale=1280:720,format=yuv420p" \
            -map 0:v:0 -map 0:a:0? \
            $STREAM_OUT < /dev/null >> "$LOG_FILE" 2>&1
        fi

        # 📺 МЕЖПРОГРАММНЫЙ БЛОК:
        # [Далее XArt] -> [Отбивка] -> [Информер] -> [Реклама с плашкой] -> [Минутка Мульт-Юмора] -> [Далее XArt] -> [Отбивка]

        # 1. Плашка «Далее в эфире» (на вход в паузу, 6 сек)
        if [ -f /tmp/all_now_playing_card.png ]; then
            ffmpeg -nostdin -re -loop 1 -i /tmp/all_now_playing_card.png -f lavfi -i anullsrc=r=48000:cl=stereo \
              -pix_fmt yuv420p -t 6 $STREAM_OUT < /dev/null >> "$LOG_FILE" 2>&1
        fi

        # 2. Отбивка перед информером
        if [ -d "$BUMP_DIR" ]; then
            BUMP_FILE=$(find "$BUMP_DIR" -type f \( -name "*.mp4" -o -name "*.mkv" -o -name "*.avi" \) 2>/dev/null | awk -v seed="$$1$(date +%s)" 'BEGIN{srand(seed)} {a[NR]=$0} END{if (NR>0) print a[int(rand()*NR)+1]}')
            if [ -n "$BUMP_FILE" ] && [ -f "$BUMP_FILE" ]; then
                ffmpeg -nostdin -re -err_detect ignore_err -fflags +genpts+igndts+discardcorrupt \
                -i "$BUMP_FILE" -vf "$VF_PAD" -map 0:v:0 -map 0:a:0? \
                $STREAM_OUT < /dev/null >> "$LOG_FILE" 2>&1
            fi
        fi

        # 3. Информер (13 сек)
        if [ -f /tmp/info_all_screen.png ]; then
            [ -f "$STATUS_FILE.infobar" ] && cat "$STATUS_FILE.infobar" > "$STATUS_FILE"
            ffmpeg -nostdin -re -loop 1 -i /tmp/info_all_screen.png -f lavfi -i anullsrc=r=48000:cl=stereo \
              -pix_fmt yuv420p -t 13 $STREAM_OUT < /dev/null >> "$LOG_FILE" 2>&1
        fi

        # 4. Рекламный блок с плашкой
        if [ -d "$ADS_DIR" ]; then
            ensure_ad_card
            if [ -f /tmp/all_ad_card.png ]; then
                ffmpeg -nostdin -re -loop 1 -i /tmp/all_ad_card.png -f lavfi -i anullsrc=r=48000:cl=stereo \
                  -pix_fmt yuv420p -t 6 $STREAM_OUT < /dev/null >> "$LOG_FILE" 2>&1
            fi

            for i in 1 2 3; do
                AD_FILE=$(find "$ADS_DIR" -type f \( -name "*.mp4" -o -name "*.mkv" -o -name "*.avi" \) 2>/dev/null | awk -v seed="$$$i$(date +%s)" 'BEGIN{srand(seed)} {a[NR]=$0} END{if (NR>0) print a[int(rand()*NR)+1]}')
                if [ -n "$AD_FILE" ] && [ -f "$AD_FILE" ]; then
                    echo "{\"title\": \"Рекламный блок\", \"quote\": \"Канал All\"}" > "$STATUS_FILE"
                    ffmpeg -nostdin -re -err_detect ignore_err -fflags +genpts+igndts+discardcorrupt \
                    -i "$AD_FILE" -vf "$VF_PAD" -map 0:v:0 -map 0:a:0? \
                    $STREAM_OUT < /dev/null >> "$LOG_FILE" 2>&1
                fi
            done
        fi

        # 5. Рубрика «Минутка Мульт-Юмора» (плашка 6с + ролик из Bump2/All)
        if [ -d "$MULT_JOKES_DIR" ]; then
            JOKE_FILE=$(find "$MULT_JOKES_DIR" -type f \( -name "*.mp4" -o -name "*.mkv" -o -name "*.avi" \) 2>/dev/null | awk -v seed="$$4$(date +%s)" 'BEGIN{srand(seed)} {a[NR]=$0} END{if (NR>0) print a[int(rand()*NR)+1]}')
            if [ -n "$JOKE_FILE" ] && [ -f "$JOKE_FILE" ]; then
                ensure_mult_card
                if [ -f /tmp/all_mult_card.png ]; then
                    ffmpeg -nostdin -re -loop 1 -i /tmp/all_mult_card.png -f lavfi -i anullsrc=r=48000:cl=stereo \
                      -pix_fmt yuv420p -t 6 $STREAM_OUT < /dev/null >> "$LOG_FILE" 2>&1
                fi

                echo "{\"title\": \"Минутка Мульт-Юмора\", \"quote\": \"Олень.ТВ All // Юмор\"}" > "$STATUS_FILE"
                ffmpeg -nostdin -re -err_detect ignore_err -fflags +genpts+igndts+discardcorrupt \
                -i "$JOKE_FILE" -vf "$VF_PAD" -map 0:v:0 -map 0:a:0? \
                $STREAM_OUT < /dev/null >> "$LOG_FILE" 2>&1
            fi
        fi

        # 6. Плашка «Далее в эфире» (на выход из паузы, 6 сек)
        if [ -f /tmp/all_now_playing_card.png ]; then
            ffmpeg -nostdin -re -loop 1 -i /tmp/all_now_playing_card.png -f lavfi -i anullsrc=r=48000:cl=stereo \
              -pix_fmt yuv420p -t 6 $STREAM_OUT < /dev/null >> "$LOG_FILE" 2>&1
        fi

        # 7. Финальная отбивка перед стартом серии/фильма
        if [ -d "$BUMP_DIR" ]; then
            BUMP_FILE=$(find "$BUMP_DIR" -type f \( -name "*.mp4" -o -name "*.mkv" -o -name "*.avi" \) 2>/dev/null | awk -v seed="$$2$(date +%s)" 'BEGIN{srand(seed)} {a[NR]=$0} END{if (NR>0) print a[int(rand()*NR)+1]}')
            if [ -n "$BUMP_FILE" ] && [ -f "$BUMP_FILE" ]; then
                ffmpeg -nostdin -re -err_detect ignore_err -fflags +genpts+igndts+discardcorrupt \
                -i "$BUMP_FILE" -vf "$VF_PAD" -map 0:v:0 -map 0:a:0? \
                $STREAM_OUT < /dev/null >> "$LOG_FILE" 2>&1
            fi
        fi

        CURR_POS=$((CURR_POS + 1))
        echo "$CURR_POS" > "$POS_FILE"
    done

    rm -f "$PLAYLIST_FILE"
    echo "1" > "$POS_FILE"
done
