#!/bin/sh
export LC_ALL=C.UTF-8
export LANG=C.UTF-8

# === НАСТРОЙКИ КАНАЛА OLD (РЕТРО-КИНО ДО 90-Х) ===
UDP_PORT="12350"
LOCKDIR="/tmp/old_channel.lock"

# Базовые пути (измените под свои точки монтирования)
MEDIA_DIR="/mnt/media"
TV_DATA_DIR="/mnt/tv"

OLD_DIR="${MEDIA_DIR}/Old"

# ⚡ ЛОГ В ОПЕРАТИВКЕ (TMPFS) — НОЛЬ НАГРУЗКИ НА ФИЗИЧЕСКИЙ ДИСК
LOG_FILE="/tmp/olentv_old.log"
STATUS_FILE="/www/status_old.json"

PLAYLIST_FILE="${TV_DATA_DIR}/old_movie_order.txt"
POS_FILE="${TV_DATA_DIR}/old_movie_pos.txt"
BUMP_DIR="${TV_DATA_DIR}/Bumpers/Old"
ADS_DIR="${TV_DATA_DIR}/Ads/Old"
WALL_DIR="${TV_DATA_DIR}/Wallpapers/Old"
ICONS_DIR="${TV_DATA_DIR}/icons"
FONT="/usr/share/fonts/ttf-dejavu/DejaVuSans.ttf"
LOGO="${TV_DATA_DIR}/logo.png"

# Параметры информера и телеметрии
WEATHER_CITY="Saint_Petersburg"
LOCATION_TEXT="ЛОКАЦИЯ: Local Region"
NODE_NAME="IMMORTALWRT"

# Базовый фильтр: строго без pad и без рамок
VF_FIT="scale=1280:720:force_original_aspect_ratio=decrease,setsar=1,format=yuv420p"

# Параметры потока с защитой сокета
STREAM_OUT="-vsync cfr -r 25 -threads 2 \
-c:v libx264 -preset superfast -tune film \
-b:v 3500k -maxrate 4500k -bufsize 7000k \
-g 50 -keyint_min 50 -sc_threshold 0 \
-color_primaries bt709 -color_trc bt709 -colorspace bt709 -color_range tv \
-c:a aac -b:a 192k -ar 48000 -ac 2 -af aresample=async=1000 \
-f mpegts udp://127.0.0.1:${UDP_PORT}?pkt_size=1316&buffer_size=4000000&reuse=1&overrun_nonfatal=1"

mkdir -p "$TV_DATA_DIR" "$WALL_DIR" "$BUMP_DIR" "$ADS_DIR"

if ! mkdir "$LOCKDIR" 2>/dev/null; then
    exit 1
fi
trap 'rm -rf "$LOCKDIR" /tmp/info_old_screen.png /tmp/old_now_playing_card.png; exit' INT TERM EXIT

# --- 1. ГЕНЕРАЦИЯ ИНФОРМЕРА (В ФОНЕ) ---
prepare_infobar() {
    NEXT_FILE="$1"
    NEXT_NAME=$(basename "$NEXT_FILE" | sed 's/\.[^.]*$//' | tr -d '"' | cut -c 1-40)

    # Погода
    W_RAW=$(curl -s -m 2 "wttr.in/${WEATHER_CITY}?format=%t|%C|%w|%h|%P" 2>/dev/null)
    TEMP=$(echo "$W_RAW" | cut -d'|' -f1 | tr -d ' ')
    COND=$(echo "$W_RAW" | cut -d'|' -f2)
    WIND=$(echo "$W_RAW" | cut -d'|' -f3)
    HUMI=$(echo "$W_RAW" | cut -d'|' -f4)
    PRES=$(echo "$W_RAW" | cut -d'|' -f5)

    [ -z "$TEMP" ] && TEMP="+16°C"
    [ -z "$COND" ] && COND="Переменная облачность"
    [ -z "$WIND" ] && WIND="3.0 м/с"
    [ -z "$HUMI" ] && HUMI="70%"
    [ -z "$PRES" ] && PRES="760 мм"

    W_ICON="$ICONS_DIR/w_cloud.png"
    case "$COND" in
        *Солнеч*|*Ясно*|*Clear*|*Sunny*) W_ICON="$ICONS_DIR/w_sun.png" ;;
        *Дожд*|*Ливен*|*Rain*|*Shower*) W_ICON="$ICONS_DIR/w_rain.png" ;;
        *Снег*|*Snow*) W_ICON="$ICONS_DIR/w_snow.png" ;;
    esac
    [ ! -f "$W_ICON" ] && W_ICON="$ICONS_DIR/w_cloud.png"

    # Праздник дня
    TODAY_DATE=$(date "+%d.%m")
    HOLIDAY_RAW=$(curl -s -m 2 "https://calend.online/today/" 2>/dev/null | grep -o 'class="holidays__item-link"[^>]*>[^<]*' | head -n 1 | sed 's/.*>//')

    if [ -z "$HOLIDAY_RAW" ]; then
        HOLIDAYS_FALLBACK="День классического кино|День советского кинематографа|Всемирный день ретро|День любителей винила|День старых добрых традиций"
        HOLIDAY_RAW=$(echo "$HOLIDAYS_FALLBACK" | awk -v seed="$$$(date +%s)" 'BEGIN{srand(seed)} {split($0, a, "|"); print a[int(rand()*length(a))+1]}')
    fi
    HOLIDAY_TEXT=$(echo "$HOLIDAY_RAW" | cut -c 1-42)

    # Uptime
    UPTIME_SEC=$(awk '{print int($1)}' /proc/uptime 2>/dev/null)
    [ -z "$UPTIME_SEC" ] && UPTIME_SEC=0
    DAYS=$((UPTIME_SEC / 86400))
    HOURS=$(( (UPTIME_SEC % 86400) / 3600 ))
    MINS=$(( (UPTIME_SEC % 3600) / 60 ))
    UPTIME_TEXT="${DAYS}d ${HOURS}h ${MINS}m"

    echo "{\"title\": \"Информер: $NEXT_NAME\", \"quote\": \"$HOLIDAY_TEXT | $TEMP\"}" > "$STATUS_FILE.infobar"

    RAND_BG=$(find "$WALL_DIR" -maxdepth 1 -type f \( -iname "*.jpg" -o -iname "*.png" -o -iname "*.jpeg" \) 2>/dev/null | awk -v seed="$$$(date +%s)" 'BEGIN{srand(seed)} {a[NR]=$0} END{if (NR>0) print a[int(rand()*NR)+1]}')
    [ ! -f "$RAND_BG" ] && RAND_BG="xc:#0f0f14"

    magick "$RAND_BG" -resize 1280x720^ -gravity center -extent 1280x720 \
      -gravity NorthWest \
      -fill "rgba(10, 8, 14, 0.85)" -draw "rectangle 0,0 1280,720" \
      -font "$FONT" \
      \
      -fill "#e2b170" -pointsize 18 -annotate +80+34 "ОЛЕНЬ.ТВ OLD // ЗОЛОТОЙ ФОНД КИНО" \
      -stroke none -fill "rgba(226, 177, 112, 0.7)" -draw "rectangle 80,48 1200,50" \
      \
      -fill "#94a3b8" -pointsize 13 -annotate +80+80 "СЛЕДУЮЩИЙ ФИЛЬМ В ЭФИРЕ" \
      -fill "#ffffff" -pointsize 26 -annotate +80+112 "$NEXT_NAME" \
      \
      -fill "rgba(20, 18, 26, 0.88)" -stroke "rgba(226, 177, 112, 0.35)" -strokewidth 1.5 \
      -draw "roundrectangle 80,145 620,580 16,16" \
      -draw "roundrectangle 660,145 1200,580 16,16" \
      \
      -stroke none \
      -fill "rgba(226, 177, 112, 0.15)" -draw "roundrectangle 95,160 320,188 6,6" \
      -fill "#e2b170" -pointsize 12 -annotate +110+179 "ПОГОДА / МЕТЕОСВОДКА" \
      -fill "rgba(255, 255, 255, 0.08)" -draw "rectangle 95,198 605,200" \
      \
      -fill "#f8fafc" -pointsize 46 -annotate +215+260 "$TEMP" \
      -fill "#38bdf8" -pointsize 16 -annotate +215+308 "$COND" \
      -fill "#94a3b8" -pointsize 13 -annotate +105+360 "ВЕТЕР: $WIND     ВЛАЖНОСТЬ: $HUMI" \
      -fill "#94a3b8" -pointsize 13 -annotate +105+388 "ДАВЛЕНИЕ: $PRES       ОСАДКИ: По сезону" \
      \
      -fill "rgba(15, 23, 42, 0.9)" -stroke "rgba(226, 177, 112, 0.4)" -strokewidth 1 \
      -draw "roundrectangle 95,430 605,555 10,10" \
      -stroke none \
      -fill "#e2b170" -pointsize 14 -annotate +115+465 "$LOCATION_TEXT" \
      -fill "#64748b" -pointsize 12 -annotate +115+495 "АТМОСФЕРА: RETRO CINEMA // СТАТУС: В ЭФИРЕ" \
      -fill "#10b981" -pointsize 12 -annotate +115+525 "СИГНАЛ: 720p 25FPS // СТАБИЛЬНЫЙ" \
      \
      -fill "rgba(226, 177, 112, 0.15)" -draw "roundrectangle 675,160 920,188 6,6" \
      -fill "#e2b170" -pointsize 12 -annotate +690+179 "КАЛЕНДАРЬ / СОБЫТИЕ ДНЯ" \
      -fill "rgba(255, 255, 255, 0.08)" -draw "rectangle 675,198 1185,200" \
      \
      -fill "rgba(15, 23, 42, 0.7)" -draw "roundrectangle 675,230 1185,390 10,10" \
      -fill "#94a3b8" -pointsize 14 -annotate +700+270 "СЕГОДНЯ ($TODAY_DATE):" \
      -fill "#ffffff" -pointsize 18 -annotate +700+320 "$HOLIDAY_TEXT" \
      \
      -fill "rgba(15, 23, 42, 0.7)" -draw "roundrectangle 675,410 1185,555 10,10" \
      -fill "#e2b170" -pointsize 14 -annotate +700+445 "РУБРИКА: ДО 1990 ГОДА" \
      -fill "#94a3b8" -pointsize 12 -annotate +700+480 "Оригинальная пленка, советская классика" \
      -fill "#94a3b8" -pointsize 12 -annotate +700+505 "и шедевры мирового кинематографа без купюр" \
      \
      -fill "#64748b" -pointsize 13 -annotate +80+635 "NODE: ${NODE_NAME} // UPTIME: ${UPTIME_TEXT} // ОЛЕНЬ.ТВ OLD RETRO BROADCAST" \
      \
      \( "$W_ICON" -resize 75x75 \) -geometry +105+235 -composite \
      /tmp/info_old_screen.png.tmp && mv /tmp/info_old_screen.png.tmp /tmp/info_old_screen.png
}

# --- 2. ЗАСТАВКА РЕКЛАМЫ (КЭШИРУЕТСЯ В /tmp) ---
ensure_ad_card() {
    [ -f /tmp/old_ad_card.png ] && return 0

    RAND_BG=$(find "$WALL_DIR" -maxdepth 1 -type f \( -iname "*.jpg" -o -iname "*.png" -o -iname "*.jpeg" \) 2>/dev/null | awk -v seed="$$$(date +%s)" 'BEGIN{srand(seed)} {a[NR]=$0} END{if (NR>0) print a[int(rand()*NR)+1]}')
    [ ! -f "$RAND_BG" ] && RAND_BG="xc:#0f0f14"

    magick "$RAND_BG" -resize 1280x720^ -gravity center -extent 1280x720 \
      -gravity NorthWest \
      -fill "rgba(10, 8, 14, 0.85)" -draw "rectangle 0,0 1280,720" \
      -font "$FONT" \
      \
      -fill "rgba(20, 18, 26, 0.90)" -stroke "rgba(226, 177, 112, 0.4)" -strokewidth 2 \
      -draw "roundrectangle 160,160 1120,560 20,20" \
      \
      -stroke none \
      -fill "rgba(226, 177, 112, 0.15)" -draw "roundrectangle 190,190 440,225 8,8" \
      -fill "#e2b170" -pointsize 15 -annotate +210+214 "РЕКЛАМНАЯ ПАУЗА" \
      \
      -fill "rgba(255, 255, 255, 0.1)" -draw "rectangle 190,240 1090,242" \
      \
      -fill "#ffffff" -pointsize 38 -annotate +190+350 "Реклама хлама" \
      -fill "#94a3b8" -pointsize 18 -annotate +190+400 "ФИЛЬМ ПРОДОЛЖИТСЯ ЧЕРЕЗ НЕСКОЛЬКО МИНУТ" \
      \
      -fill "#64748b" -pointsize 14 -annotate +190+525 "OLD BROADCAST // ОСТАВАЙТЕСЬ С НАМИ" \
      /tmp/old_ad_card.png
}

# --- 3. ПЛАШКА «ДАЛЕЕ В ЭФИРЕ» (В /tmp) ---
prepare_now_playing_card() {
    NEXT_FILE="$1"
    N_NAME=$(basename "$NEXT_FILE" | sed 's/\.[^.]*$//' | tr -d '"' | cut -c 1-45)
    PARENT_DIR=$(dirname "$NEXT_FILE")

    RAND_XART_BG=""
    if [ -d "$PARENT_DIR/XArt" ]; then
        RAND_XART_BG=$(find "$PARENT_DIR/XArt" -type f \( -iname "*.jpg" -o -iname "*.png" -o -iname "*.jpeg" \) 2>/dev/null | awk -v seed="$$$(date +%s)" 'BEGIN{srand(seed)} {a[NR]=$0} END{if (NR>0) print a[int(rand()*NR)+1]}')
    fi
    if [ -z "$RAND_XART_BG" ] || [ ! -f "$RAND_XART_BG" ]; then
        RAND_XART_BG=$(find "$WALL_DIR" -maxdepth 1 -type f \( -iname "*.jpg" -o -iname "*.png" -o -iname "*.jpeg" \) 2>/dev/null | awk -v seed="$$$(date +%s)" 'BEGIN{srand(seed)} {a[NR]=$0} END{if (NR>0) print a[int(rand()*NR)+1]}')
    fi
    [ ! -f "$RAND_XART_BG" ] && RAND_XART_BG="xc:#0f0f14"

    magick "$RAND_XART_BG" -resize 1280x720^ -gravity center -extent 1280x720 \
      -gravity NorthWest -font "$FONT" \
      \
      -fill "rgba(10, 8, 14, 0.88)" -stroke "rgba(226, 177, 112, 0.7)" -strokewidth 1.5 \
      -draw "roundrectangle 240,40 1040,165 14,14" \
      -stroke none \
      -fill "#e2b170" -pointsize 14 -annotate +270+75 "СЕЙЧАС В ЭФИРЕ // ДАЛЕЕ" \
      -fill "rgba(255, 255, 255, 0.15)" -draw "rectangle 270,88 1010,90" \
      -fill "#ffffff" -pointsize 26 -annotate +270+135 "$N_NAME" \
      \
      -fill "rgba(0, 0, 0, 0.85)" -draw "rectangle 0,685 1280,720" \
      -fill "#64748b" -pointsize 13 -annotate +50+708 "OLD RETRO CINEMA // ОЛЕНЬ.ТВ LIVE" \
      /tmp/old_now_playing_card.png.tmp && mv /tmp/old_now_playing_card.png.tmp /tmp/old_now_playing_card.png
}

ensure_ad_card &

# === ОСНОВНОЙ ЦИКЛ ВЕЩАНИЯ ===
while true; do
    # Обрезаем лог в RAM, чтобы он не раздувался выше 2000 строк
    [ -f "$LOG_FILE" ] && tail -n 2000 "$LOG_FILE" > "$LOG_FILE.tmp" 2>/dev/null && mv "$LOG_FILE.tmp" "$LOG_FILE" 2>/dev/null

    if [ ! -f "$PLAYLIST_FILE" ] || [ ! -s "$PLAYLIST_FILE" ]; then
        echo "[$(date)] 🎲 Перемешиваем библиотеку ретро-кино для канала Old..." >> "$LOG_FILE"
        SEED="$(date +%s)$$$(awk '{print $1}' /proc/uptime 2>/dev/null | tr -d .)"

        find "$OLD_DIR" -type f \( -name "*.mp4" -o -name "*.mkv" -o -name "*.avi" -o -name "*.ts" \) 2>/dev/null | awk -v seed="$SEED" '
        BEGIN { srand(seed) }
        { a[NR] = $0 }
        END {
            for (i = NR; i > 0; i--) {
                r = int(rand() * i) + 1
                tmp = a[i]; a[i] = a[r]; a[r] = tmp
                print a[i]
            }
        }' > "$PLAYLIST_FILE"
        echo "1" > "$POS_FILE"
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

        # Фоновый рендер информера пока идёт фильм
        prepare_infobar "$NEXT_FILE" &

        echo "[$(date)] 🎬 Play Old Movie [$CURR_POS/$TOTAL_FILES]: $file" >> "$LOG_FILE"
        SHOW_NAME=$(basename "$file" | tr -d '"')
        echo "{\"title\": \"$SHOW_NAME\", \"quote\": \"Олень.ТВ Old // Золотая коллекция кино\"}" > "$STATUS_FILE"

        # 🎬 1. Основной фильм
        if [ -f "$LOGO" ]; then
            ffmpeg -nostdin -re \
            -i "$file" -i "$LOGO" \
            -filter_complex "[0:v]scale=1280:720:force_original_aspect_ratio=decrease,setsar=1[scaled]; [scaled][1:v]overlay=W-w-30:30,format=yuv420p[v]" \
            -map "[v]" -map 0:a:0? \
            $STREAM_OUT < /dev/null >> "$LOG_FILE" 2>&1
        else
            ffmpeg -nostdin -re \
            -i "$file" \
            -vf "$VF_FIT" \
            -map 0:v:0 -map 0:a:0? \
            $STREAM_OUT < /dev/null >> "$LOG_FILE" 2>&1
        fi

        FF_EXIT=$?
        if [ $FF_EXIT -ne 0 ]; then
            echo "[$(date)] ⚠️ FFmpeg упал с ошибкой ($FF_EXIT). Пауза 5 сек..." >> "$LOG_FILE"
            sleep 5
        fi

        # 📺 МЕЖПРОГРАММНЫЙ БЛОК:

        # 1. Отбивка после фильма
        if [ -d "$BUMP_DIR" ]; then
            BUMP_FILE=$(find "$BUMP_DIR" -type f \( -name "*.mp4" -o -name "*.mkv" -o -name "*.avi" \) 2>/dev/null | awk -v seed="$$1$(date +%s)" 'BEGIN{srand(seed)} {a[NR]=$0} END{if (NR>0) print a[int(rand()*NR)+1]}')
            if [ -n "$BUMP_FILE" ] && [ -f "$BUMP_FILE" ]; then
                ffmpeg -nostdin -re \
                -i "$BUMP_FILE" \
                -vf "$VF_FIT" \
                -map 0:v:0 -map 0:a:0? \
                $STREAM_OUT < /dev/null >> "$LOG_FILE" 2>&1
            fi
        fi

        # 2. Информер (12 сек)
        if [ -f /tmp/info_old_screen.png ]; then
            [ -f "$STATUS_FILE.infobar" ] && cat "$STATUS_FILE.infobar" > "$STATUS_FILE"
            ffmpeg -nostdin -re -loop 1 -i /tmp/info_old_screen.png -f lavfi -i anullsrc=r=48000:cl=stereo \
              -pix_fmt yuv420p -t 12 $STREAM_OUT < /dev/null >> "$LOG_FILE" 2>&1
        fi

        # 3. Заставка рекламы (6 сек)
        ensure_ad_card
        if [ -f /tmp/old_ad_card.png ]; then
            ffmpeg -nostdin -re -loop 1 -i /tmp/old_ad_card.png -f lavfi -i anullsrc=r=48000:cl=stereo \
              -pix_fmt yuv420p -t 6 $STREAM_OUT < /dev/null >> "$LOG_FILE" 2>&1
        fi

        # 4. Реклама (3 ролика) + ФОНОВАЯ подготовка плашки «Далее»
        if [ -d "$ADS_DIR" ]; then
            prepare_now_playing_card "$NEXT_FILE" &

            for i in 1 2 3; do
                AD_FILE=$(find "$ADS_DIR" -type f \( -name "*.mp4" -o -name "*.mkv" -o -name "*.avi" \) 2>/dev/null | awk -v seed="$$$i$(date +%s)" 'BEGIN{srand(seed)} {a[NR]=$0} END{if (NR>0) print a[int(rand()*NR)+1]}')
                if [ -n "$AD_FILE" ] && [ -f "$AD_FILE" ]; then
                    echo "{\"title\": \"Рекламный блок\", \"quote\": \"Канал Old\"}" > "$STATUS_FILE"
                    ffmpeg -nostdin -re \
                    -i "$AD_FILE" \
                    -vf "$VF_FIT" \
                    -map 0:v:0 -map 0:a:0? \
                    $STREAM_OUT < /dev/null >> "$LOG_FILE" 2>&1
                fi
            done
        fi

        # 5. Заставка «Далее в эфире» (6 сек)
        if [ -f /tmp/old_now_playing_card.png ]; then
            ffmpeg -nostdin -re -loop 1 -i /tmp/old_now_playing_card.png -f lavfi -i anullsrc=r=48000:cl=stereo \
              -pix_fmt yuv420p -t 6 $STREAM_OUT < /dev/null >> "$LOG_FILE" 2>&1
        fi

        # 6. Отбивка перед следующим фильмом
        if [ -d "$BUMP_DIR" ]; then
            BUMP_FILE=$(find "$BUMP_DIR" -type f \( -name "*.mp4" -o -name "*.mkv" -o -name "*.avi" \) 2>/dev/null | awk -v seed="$$2$(date +%s)" 'BEGIN{srand(seed)} {a[NR]=$0} END{if (NR>0) print a[int(rand()*NR)+1]}')
            if [ -n "$BUMP_FILE" ] && [ -f "$BUMP_FILE" ]; then
                ffmpeg -nostdin -re \
                -i "$BUMP_FILE" \
                -vf "$VF_FIT" \
                -map 0:v:0 -map 0:a:0? \
                $STREAM_OUT < /dev/null >> "$LOG_FILE" 2>&1
            fi
        fi

        CURR_POS=$((CURR_POS + 1))
        echo "$CURR_POS" > "$POS_FILE"
    done

    rm -f "$PLAYLIST_FILE"
    echo "1" > "$POS_FILE"
done
