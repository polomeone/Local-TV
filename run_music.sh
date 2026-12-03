#!/bin/sh
export LC_ALL=C.UTF-8
export LANG=C.UTF-8

# === НАСТРОЙКИ КАНАЛА MUSIC ===
UDP_PORT="12348"
LOG_FILE="/tmp/olentv_music.log"
LOCKDIR="/tmp/music_script.lock"
STATUS_FILE="/www/status_music.json"

# Базовые пути (измените под свои точки монтирования)
MEDIA_DIR="/mnt/media"
TV_DATA_DIR="/mnt/tv"

LOGO="${TV_DATA_DIR}/logo.png"

# Папки контента
DIR_METALL="${MEDIA_DIR}/Metal/Metal"
DIR_LIVE="${MEDIA_DIR}/Metal/Live"
DIR_00S="${MEDIA_DIR}/Metal/90-e"
DIR_Temp="${MEDIA_DIR}/Metal/Temp"
BUMP_DIR="${MEDIA_DIR}/Metal/Bumpers"
SCHEDULE_IMG="${TV_DATA_DIR}/Wallpapers/Music/schedule.png"

# Плейлисты очереди в RAM
PL_METALL="/tmp/music_metall.txt"
PL_LIVE="/tmp/music_live.txt"
PL_00S="/tmp/music_90e.txt"
PL_TEMP="/tmp/music_temp.txt"

# Железобетонный поток (CBR-коридор, VBV, защита сокета)
STREAM_OUT="-sws_flags fast_bilinear -vsync cfr -r 25 -threads 2 \
-c:v libx264 -preset superfast \
-b:v 3500k -maxrate 4500k -bufsize 7000k \
-g 50 -keyint_min 50 -sc_threshold 0 \
-c:a aac -b:a 256k -ar 48000 -ac 2 -af aresample=async=1000 \
-f mpegts udp://127.0.0.1:${UDP_PORT}?pkt_size=1316&buffer_size=4000000&reuse=1&overrun_nonfatal=1"

# Масштабирование в эфир
VF_FIT="scale=1280:720:force_original_aspect_ratio=decrease,setsar=1,format=yuv420p"

if ! mkdir "$LOCKDIR" 2>/dev/null; then
    exit 1
fi
trap 'rm -rf "$LOCKDIR" "$PL_METALL" "$PL_LIVE" "$PL_00S" "$PL_TEMP"; exit' INT TERM EXIT

# Проверка накопителя: если диск не смонтирован, стоп без создания пустых папок
if [ ! -d "${MEDIA_DIR}/Metal" ]; then
    echo "[$(date)] ❌ Ошибка: ${MEDIA_DIR}/Metal не существует или не смонтирован!" >> "$LOG_FILE"
    exit 1
fi

get_next_track() {
    TARGET_DIR="$1"
    TARGET_PL="$2"

    if [ ! -s "$TARGET_PL" ]; then
        SEED="$(date +%s)$$$(awk '{print $1}' /proc/uptime 2>/dev/null | tr -d .)"
        find "$TARGET_DIR" -type f \( -name "*.mp4" -o -name "*.mkv" -o -name "*.avi" -o -name "*.ts" \) 2>/dev/null \
        | awk -v seed="$SEED" 'BEGIN{srand(seed)} {print rand() "\t" $0}' \
        | sort -n \
        | cut -f2- > "$TARGET_PL"
    fi

    NEXT_FILE=$(head -n 1 "$TARGET_PL" 2>/dev/null)
    [ -n "$NEXT_FILE" ] && sed -i '1d' "$TARGET_PL"
    echo "$NEXT_FILE"
}

CLIP_COUNTER=0
BUMP_INTERVAL=$(( (RANDOM % 3) + 3 ))

while true; do
    HOUR=$(date +%H | sed 's/^0//')
    [ -z "$HOUR" ] && HOUR=0
    DOW=$(date +%u)

    # === СЕТКА ВЕЩАНИЯ ===
    # 1. Ежедневно 22:00 - 00:00: Ретро 00-е
    if [ "$HOUR" -ge 22 ] && [ "$HOUR" -lt 24 ]; then
        FILE=$(get_next_track "$DIR_00S" "$PL_00S")
        BLOCK_TAG="Ретро 00-е [22:00-00:00]"
        IS_CONCERT=0

    # 2. Выходные: Живые концерты нон-стоп
    elif [ "$DOW" -eq 6 ] || [ "$DOW" -eq 7 ]; then
        FILE=$(get_next_track "$DIR_LIVE" "$PL_LIVE")
        BLOCK_TAG="Weekend Live Concerts"
        IS_CONCERT=1

    # 3. Тестовый блок новинок: каждые 3 часа (03, 06, 09, 12, 15, 18, 21)
    elif [ "$((HOUR % 3))" -eq 0 ]; then
        FILE=$(get_next_track "$DIR_Temp" "$PL_TEMP")
        BLOCK_TAG="Test Lab // Новинки"
        IS_CONCERT=0

        # Страховка: если в Temp ничего нет — бесшовно играем основной метал
        if [ -z "$FILE" ] || [ ! -f "$FILE" ]; then
            FILE=$(get_next_track "$DIR_METALL" "$PL_METALL")
            BLOCK_TAG="Heavy & Metal"
        fi

    # 4. Основной эфир по будням
    else
        FILE=$(get_next_track "$DIR_METALL" "$PL_METALL")
        BLOCK_TAG="Heavy & Metal"
        IS_CONCERT=0
    fi

    # Аварийная проверка
    if [ -z "$FILE" ] || [ ! -f "$FILE" ]; then
        echo "[$(date)] ⚠️ Нет файлов в блоке $BLOCK_TAG. Ожидание..." >> "$LOG_FILE"
        sleep 5
        continue
    fi

    SHOW_NAME=$(basename "$FILE" | sed 's/\.[^.]*$//' | tr -d '"')
    echo "{\"title\": \"$SHOW_NAME\", \"quote\": \"Олень.ТВ Music // $BLOCK_TAG\"}" > "$STATUS_FILE"
    echo "[$(date)] 🎬 Play: $FILE" >> "$LOG_FILE"

    # Воспроизведение трека
    if [ -f "$LOGO" ]; then
        ffmpeg -nostdin -re \
        -i "$FILE" -i "$LOGO" \
        -filter_complex "[0:v]scale=1280:720:force_original_aspect_ratio=decrease,setsar=1[scaled]; \
                         [scaled][1:v]overlay=W-w-30:30,format=yuv420p[v]" \
        -map "[v]" -map 0:a:0? \
        $STREAM_OUT < /dev/null >> "$LOG_FILE" 2>&1
    else
        ffmpeg -nostdin -re \
        -i "$FILE" \
        -vf "$VF_FIT" \
        -map 0:v:0 -map 0:a:0? \
        $STREAM_OUT < /dev/null >> "$LOG_FILE" 2>&1
    fi

    CLIP_COUNTER=$((CLIP_COUNTER + 1))

    # Межпрограммный блок (каждые 3-5 клипов или после концерта)
    if [ "$CLIP_COUNTER" -ge "$BUMP_INTERVAL" ] || [ "$IS_CONCERT" -eq 1 ]; then
        # Отбивка
        if [ -d "$BUMP_DIR" ]; then
            BUMP_FILE=$(find "$BUMP_DIR" -type f \( -name "*.mp4" -o -name "*.mkv" -o -name "*.avi" \) 2>/dev/null | awk -v seed="$$$(date +%s)" 'BEGIN{srand(seed)} {a[NR]=$0} END{if (NR>0) print a[int(rand()*NR)+1]}')
            if [ -n "$BUMP_FILE" ] && [ -f "$BUMP_FILE" ]; then
                ffmpeg -nostdin -re -i "$BUMP_FILE" -vf "$VF_FIT" -map 0:v:0 -map 0:a:0? $STREAM_OUT < /dev/null >> "$LOG_FILE" 2>&1
            fi
        fi

        # Заставка с расписанием
        if [ -f "$SCHEDULE_IMG" ]; then
            echo "{\"title\": \"Сетка вещания\", \"quote\": \"Олень.ТВ Music // Расписание\"}" > "$STATUS_FILE"
            ffmpeg -nostdin -re -loop 1 -i "$SCHEDULE_IMG" -f lavfi -i anullsrc=r=48000:cl=stereo \
            -vf "$VF_FIT" -pix_fmt yuv420p -t 8 $STREAM_OUT < /dev/null >> "$LOG_FILE" 2>&1
        fi

        CLIP_COUNTER=0
        BUMP_INTERVAL=$(( (RANDOM % 3) + 3 ))
    fi
done
