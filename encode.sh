#!/bin/bash

shopt -s nullglob nocaseglob

# ==============================================================================
# ОБЩИЕ ВСПОМОГАТЕЛЬНЫЕ ФУНКЦИИ
# ==============================================================================

get_duration_format_first() {
    local file="$1"
    local sec
    sec=$(ffprobe -v error -show_entries format=duration -of default=noprint_wrappers=1:nokey=1 "$file" | head -n 1 | cut -d'.' -f1)
    if [ -z "$sec" ] || [ "$sec" = "N/A" ] || [ "$sec" = "0" ]; then
        sec=$(ffprobe -v error -select_streams v:0 -show_entries stream=duration -of default=noprint_wrappers=1:nokey=1 "$file" | head -n 1 | cut -d'.' -f1)
    fi
    [ -z "$sec" ] || [ "$sec" = "N/A" ] && sec=0
    echo "$sec"
}

get_duration_stream_first() {
    local file="$1"
    local sec
    sec=$(ffprobe -v error -select_streams v:0 -show_entries stream=duration -of default=noprint_wrappers=1:nokey=1 "$file" | head -n 1 | cut -d'.' -f1)
    if [ -z "$sec" ] || [ "$sec" = "N/A" ] || [ "$sec" -le 0 ] 2>/dev/null; then
        sec=$(ffprobe -v error -show_entries format=duration -of default=noprint_wrappers=1:nokey=1 "$file" | head -n 1 | cut -d'.' -f1)
    fi
    echo "${sec:-0}"
}

# Выбор русской аудиодорожки по тегам или 0:a:0 по умолчанию
select_rus_audio() {
    local file="$1"
    local verbose="${2:-1}"
    local audio_count audio_index

    if [ "$verbose" -eq 1 ]; then
        audio_count=$(ffprobe -v error -select_streams a -show_entries stream=index -of csv=p=0 "$file" 2>/dev/null | wc -l)
    fi

    audio_index=$(ffprobe -v error -select_streams a -show_entries stream=index:stream_tags=language,title -of csv=p=0 "$file" 2>/dev/null | awk -F',' '
    BEGIN { IGNORECASE=1 }
    {
        lang = $2;
        title = $3;
        if (lang ~ /^(rus|ru)$/ || title ~ /rus/ || title ~ /рус/ || title ~ /дубл/ || title ~ /мво/ || title ~ /дво/ || title ~ /проф/ || title ~ /закадр/) {
            print NR-1;
            exit;
        }
    }')

    if [ -z "$audio_index" ]; then
        audio_index=0
        [ "$verbose" -eq 1 ] && echo "   -> Тегов языка нет (дорожек: $audio_count). Берем первую (0:a:0)..." >&2
    else
        [ "$verbose" -eq 1 ] && echo "   -> Найдена русская аудиодорожка по тегам (индекс: #${audio_index})" >&2
    fi

    echo "0:a:${audio_index}"
}

# Поиск форсированных субтитров (внешние -> встроенные) для сериалов и кино
find_subtitles_standard() {
    local file="$1"
    local name="$2"
    local cut_start="$3"
    local verbose="${4:-1}"
    local sub_filter=""
    local ext_sub=""
    local ext esc_sub sub_index esc_file

    for ext in \
        "sub.rus.forced" \
        "sub.rus.forced.srt" \
        "sub.rus.forced.ass" \
        "rus.forced.srt" \
        "rus.forced.ass" \
        "forced.srt" \
        "forced.ass" \
        "rus.signs.srt" \
        "rus.signs.ass" \
        "signs.srt" \
        "signs.ass"
    do
        if [ -f "${name}.${ext}" ]; then
            ext_sub="${name}.${ext}"
            break
        fi
    done

    if [ -n "$ext_sub" ]; then
        esc_sub=$(echo "$ext_sub" | sed "s/[:\']/\\\\&/g")
        if [ "$cut_start" -gt 0 ]; then
            sub_filter="setpts=PTS+(${cut_start}/TB),subtitles='${esc_sub}',setpts=PTS-STARTPTS,"
        else
            sub_filter="subtitles='${esc_sub}',"
        fi
        if [ "$verbose" -eq 1 ]; then
            echo "   -> Найдены внешние форсированные субтитры: $ext_sub (вшиваем с синхронизацией)..." >&2
        else
            echo "   -> Найдены внешние субтитры: $ext_sub" >&2
        fi
    else
        sub_index=$(ffprobe -v error -select_streams s -show_entries stream=index:stream_disposition=forced:stream_tags=language,title -of compact=p=0:nk=1 "$file" 2>/dev/null | awk -F'|' '
        BEGIN { IGNORECASE=1 }
        {
            line = $0;
            is_forced = (line ~ /disposition:forced=1/ || line ~ /forced/ || line ~ /надпис/ || line ~ /форс/ || line ~ /sign/ || line ~ /иноязыч/ || line ~ /вставочн/ || line ~ /второстепен/);
            is_eng = (line ~ /tag:language=eng/ && line !~ /rus/ && line !~ /рус/);

            if (is_forced && !is_eng) {
                print NR-1;
                exit;
            }
        }')

        if [ -n "$sub_index" ]; then
            esc_file=$(echo "$file" | sed "s/[:\']/\\\\&/g")
            if [ "$cut_start" -gt 0 ]; then
                sub_filter="setpts=PTS+(${cut_start}/TB),subtitles='${esc_file}':si=${sub_index},setpts=PTS-STARTPTS,"
            else
                sub_filter="subtitles='${esc_file}':si=${sub_index},"
            fi
            if [ "$verbose" -eq 1 ]; then
                echo "   -> Вшиваем встроенные форсированные субтитры (дорожка #${sub_index})..." >&2
            else
                echo "   -> Вшиваем встроенные субтитры (#${sub_index})..." >&2
            fi
        fi
    fi

    echo "$sub_filter"
}

# ==============================================================================
# ПРЕСЕТ 1: SYFY (serialB-Dark.sh)
# ==============================================================================
encode_syfy() {
    echo "==================================================="
    echo "   Сжатие H.265 10-bit Slow для SyFy [CRF 21]"
    echo "   [Broadcast Ready: -16 LUFS 2-Pass // Keyint 100]  "
    echo "   [Обрезка: старт ${CUT_START}с // конец ${CUT_END}с]"
    echo "==================================================="
    echo ""

    local FADE_DUR=${FADE_DUR:-1.5}
    mkdir -p "ready"

    for file in *.mkv *.mp4 *.avi *.mov *.wmv *.m4v *.webm *.ts *.m2ts; do
        [ -f "$file" ] || continue
        local name="${file%.*}"
        echo "[Обработка]: $file ..."

        # 1. Определение длительности и высоты
        local TOTAL_SEC SRC_H
        TOTAL_SEC=$(get_duration_format_first "$file")
        SRC_H=$(ffprobe -v error -select_streams v:0 -show_entries stream=height -of default=noprint_wrappers=1:nokey=1 "$file")

        # 2. Безопасный поиск полос ТОЛЬКО сверху и снизу (ширина 100% не трогается)
        local CROP_FILTER=""
        if [ "$TOTAL_SEC" -gt 60 ] && [ -n "$SRC_H" ]; then
            local BEST_H=0 BEST_Y=0 P_RATIO POS DET CH CY
            for P_RATIO in 2 4 6 8; do
                POS=$(( TOTAL_SEC * P_RATIO / 10 ))
                DET=$(ffmpeg -hide_banner -ss "$POS" -i "$file" -vframes 40 -vf "cropdetect=24:16:0" -f null - 2>&1 | awk -F 'crop=' '/crop=/ {print $2}' | tail -n 1)
                if [ -n "$DET" ]; then
                    CH=$(echo "$DET" | cut -d':' -f2)
                    CY=$(echo "$DET" | cut -d':' -f4)
                    if [ -n "$CH" ] && [ "$CH" -gt "$BEST_H" ]; then
                        BEST_H=$CH
                        BEST_Y=$CY
                    fi
                fi
            done

            if [ "$BEST_H" -gt 0 ] && [ "$BEST_H" -lt "$((SRC_H - 16))" ]; then
                CROP_FILTER="crop=in_w:${BEST_H}:0:${BEST_Y},"
                echo "   -> Найдена рамка: срезаем полосы сверху/снизу (${BEST_H}px), ширина не тронута."
            fi
        fi

        # 3. Субтитры и аудиодорожка
        local SUB_FILTER AUDIO_MAP
        SUB_FILTER=$(find_subtitles_standard "$file" "$name" "$CUT_START" 1)
        AUDIO_MAP=$(select_rus_audio "$file" 1)

        # 4. Расчет таймингов (перед замером звука)
        local START_PARAM="" CUT_PARAM="" PLAY_DUR
        if [ "$TOTAL_SEC" -gt "$((CUT_START + CUT_END))" ] && [ "$((CUT_START + CUT_END))" -gt 0 ]; then
            PLAY_DUR=$((TOTAL_SEC - CUT_START - CUT_END))
            [ "$CUT_START" -gt 0 ] && START_PARAM="-ss $CUT_START"
            [ "$CUT_END" -gt 0 ] && CUT_PARAM="-t $PLAY_DUR"
        else
            PLAY_DUR=$TOTAL_SEC
        fi

        # 5. Базовые фильтры видео (сохранение обрезанной высоты без вертикальных полей)
        local VF_BASE="${SUB_FILTER}${CROP_FILTER}scale=w=1280:h=720:force_original_aspect_ratio=decrease:force_divisible_by=2,pad=1280:ih:(1280-iw)/2:0:color=black,setsar=1"

        # 5.1. Определение каналов и фазовый даунмикс
        local CHANNELS DOWNMIX=""
        CHANNELS=$(ffprobe -v error -select_streams "$AUDIO_MAP" -show_entries stream=channels -of csv=p=0 "$file" 2>/dev/null | head -n 1)
        CHANNELS=${CHANNELS:-2}
        if [ "$CHANNELS" -gt 2 ]; then
            echo "   -> Найдена дорожка $CHANNELS ch (5.1/7.1). Включаем фазовый даунмикс в стерео..."
            DOWNMIX="pan=stereo|c0=FL+0.707*FC+0.707*BL|c1=FR+0.707*FC+0.707*BR,"
        fi

        # 5.2. Первый проход: замер EBU R128 (-16 LUFS)
        echo "   -> Замер громкости EBU R128 (-16 LUFS)..."
        local LN_JSON MEAS_I MEAS_TP MEAS_LRA MEAS_THRESH MEAS_OFFSET AF_BASE
        LN_JSON=$(ffmpeg -nostdin -hide_banner \
            -err_detect ignore_err -fflags +genpts+igndts+discardcorrupt \
            $START_PARAM -i "$file" $CUT_PARAM \
            -vn -sn -map "$AUDIO_MAP" \
            -af "${DOWNMIX}aresample=async=1,highpass=f=40,loudnorm=I=-16:TP=-1.5:LRA=11:print_format=json" \
            -f null - 2>&1)

        MEAS_I=$(echo "$LN_JSON" | awk -F '"' '/input_i/ {print $4}')
        MEAS_TP=$(echo "$LN_JSON" | awk -F '"' '/input_tp/ {print $4}')
        MEAS_LRA=$(echo "$LN_JSON" | awk -F '"' '/input_lra/ {print $4}')
        MEAS_THRESH=$(echo "$LN_JSON" | awk -F '"' '/input_thresh/ {print $4}')
        MEAS_OFFSET=$(echo "$LN_JSON" | awk -F '"' '/target_offset/ {print $4}')

        if [ -n "$MEAS_I" ] && [ "$MEAS_I" != "N/A" ]; then
            echo "   -> Уровень дорожки: ${MEAS_I} LUFS (Offset: ${MEAS_OFFSET}). Линейный 2-pass режим."
            AF_BASE="${DOWNMIX}aresample=async=1,highpass=f=40,loudnorm=I=-16:TP=-1.5:LRA=11:measured_I=${MEAS_I}:measured_TP=${MEAS_TP}:measured_LRA=${MEAS_LRA}:measured_thresh=${MEAS_THRESH}:offset=${MEAS_OFFSET}:linear=true"
        else
            echo "   -> [Замер не удался] Fallback на 1-проходный режим..."
            AF_BASE="${DOWNMIX}aresample=async=1,highpass=f=40,loudnorm=I=-16:TP=-1.5:LRA=11:linear=true"
        fi

        # 6. Сборка фейдов и таймкодов
        local VF_FILTER="setpts=PTS-STARTPTS,${VF_BASE}"
        local AF_FILTER="${AF_BASE}"
        local IS_ENOUGH_LEN FADE_OUT_START

        IS_ENOUGH_LEN=$(LC_NUMERIC=C awk "BEGIN {print ($PLAY_DUR > ($FADE_DUR * 2) && $FADE_DUR > 0) ? 1 : 0}")
        if [ "$IS_ENOUGH_LEN" -eq 1 ]; then
            FADE_OUT_START=$(LC_NUMERIC=C awk "BEGIN {printf \"%.3f\", $PLAY_DUR - $FADE_DUR}")
            if [ "$CUT_START" -gt 0 ]; then
                VF_FILTER="${VF_FILTER},fade=t=in:st=0:d=${FADE_DUR}"
                AF_FILTER="${AF_FILTER},afade=t=in:st=0:d=${FADE_DUR}"
            fi
            VF_FILTER="${VF_FILTER},fade=t=out:st=${FADE_OUT_START}:d=${FADE_DUR}"
            AF_FILTER="${AF_FILTER},afade=t=out:st=${FADE_OUT_START}:d=${FADE_DUR}"
        fi
        VF_FILTER="${VF_FILTER},format=yuv420p10le"

        # 7. Кодирование: H.265 Slow, CRF 21 + лимит VBV
        nice -n 19 ffmpeg -hide_banner -loglevel error -stats \
            -err_detect ignore_err \
            -fflags +genpts+igndts+discardcorrupt \
            $START_PARAM -i "$file" $CUT_PARAM \
            -map 0:v:0 -map "$AUDIO_MAP" \
            -vf "$VF_FILTER" \
            -af "$AF_FILTER" \
            -c:v libx265 -crf 21 -preset slow \
            -x265-params "no-sao=1:aq-mode=3:aq-strength=1.1:qg-size=16:deblock=-1:-1:cbqpoffs=-1:crqpoffs=-1:psy-rd=2.0:rdoq-level=2:psy-rdoq=1.0:qcomp=0.65:vbv-maxrate=1900:vbv-bufsize=5700:keyint=100:min-keyint=25" \
            -pix_fmt yuv420p10le \
            -c:a aac -b:a 192k -ac 2 -ar 48000 \
            -metadata title="$name" \
            -metadata:s:a:0 language=rus \
            -metadata:s:a:0 title="Русский (Стерео)" \
            -movflags +faststart \
            "ready/${name}.mp4"
    done

    echo ""
    echo "==================================================="
    echo "   ГОТОВО! Файлы сохранены в папку ready"
    echo "==================================================="
}

# ==============================================================================
# ПРЕСЕТ 2: УНИВЕРСАЛЬНЫЙ (serialB-00.sh)
# ==============================================================================
encode_universal() {
    echo "==================================================="
    echo "   Универсальное сжатие H.265 10-bit [CRF 22] Slow"
    echo "   [Broadcast Ready: -16 LUFS 2-Pass // Keyint 100]  "
    echo "   [Обрезка: старт ${CUT_START}с // конец ${CUT_END}с]"
    echo "==================================================="
    echo ""

    local FADE_DUR=${FADE_DUR:-1.5}
    mkdir -p "ready"

    for file in *.mkv *.mp4 *.avi *.mov *.wmv *.webm *.ts *.m2ts; do
        [ -f "$file" ] || continue
        local name="${file%.*}"
        echo "[Обработка]: $file ..."

        local TOTAL_SEC SRC_H
        TOTAL_SEC=$(get_duration_format_first "$file")
        SRC_H=$(ffprobe -v error -select_streams v:0 -show_entries stream=height -of default=noprint_wrappers=1:nokey=1 "$file")

        local CROP_FILTER=""
        if [ "$TOTAL_SEC" -gt 60 ] && [ -n "$SRC_H" ]; then
            local BEST_H=0 BEST_Y=0 P_RATIO POS DET CH CY
            for P_RATIO in 2 4 6 8; do
                POS=$(( TOTAL_SEC * P_RATIO / 10 ))
                DET=$(ffmpeg -hide_banner -ss "$POS" -i "$file" -vframes 40 -vf "cropdetect=24:16:0" -f null - 2>&1 | awk -F 'crop=' '/crop=/ {print $2}' | tail -n 1)
                if [ -n "$DET" ]; then
                    CH=$(echo "$DET" | cut -d':' -f2)
                    CY=$(echo "$DET" | cut -d':' -f4)
                    if [ -n "$CH" ] && [ "$CH" -gt "$BEST_H" ]; then
                        BEST_H=$CH
                        BEST_Y=$CY
                    fi
                fi
            done

            if [ "$BEST_H" -gt 0 ] && [ "$BEST_H" -lt "$((SRC_H - 16))" ]; then
                CROP_FILTER="crop=in_w:${BEST_H}:0:${BEST_Y},"
                echo "   -> Найдена рамка: срезаем полосы сверху/снизу (${BEST_H}px), ширина не тронута."
            fi
        fi

        local SUB_FILTER AUDIO_MAP
        SUB_FILTER=$(find_subtitles_standard "$file" "$name" "$CUT_START" 0)
        AUDIO_MAP=$(select_rus_audio "$file" 0)

        local START_PARAM="" CUT_PARAM="" PLAY_DUR
        if [ "$TOTAL_SEC" -gt "$((CUT_START + CUT_END))" ] && [ "$((CUT_START + CUT_END))" -gt 0 ]; then
            PLAY_DUR=$((TOTAL_SEC - CUT_START - CUT_END))
            [ "$CUT_START" -gt 0 ] && START_PARAM="-ss $CUT_START"
            [ "$CUT_END" -gt 0 ] && CUT_PARAM="-t $PLAY_DUR"
        else
            PLAY_DUR=$TOTAL_SEC
        fi

        local VF_BASE="${SUB_FILTER}${CROP_FILTER}scale=w=1280:h=720:force_original_aspect_ratio=decrease:force_divisible_by=2,pad=1280:ih:(1280-iw)/2:0:color=black,setsar=1"

        local CHANNELS DOWNMIX=""
        CHANNELS=$(ffprobe -v error -select_streams "$AUDIO_MAP" -show_entries stream=channels -of csv=p=0 "$file" 2>/dev/null | head -n 1)
        CHANNELS=${CHANNELS:-2}
        if [ "$CHANNELS" -gt 2 ]; then
            echo "   -> Найдена дорожка $CHANNELS ch (5.1/7.1). Включаем фазовый даунмикс в стерео..."
            DOWNMIX="pan=stereo|c0=FL+0.707*FC+0.707*BL|c1=FR+0.707*FC+0.707*BR,"
        fi

        echo "   -> Замер громкости EBU R128 (-16 LUFS)..."
        local LN_JSON MEAS_I MEAS_TP MEAS_LRA MEAS_THRESH MEAS_OFFSET AF_BASE
        LN_JSON=$(ffmpeg -nostdin -hide_banner \
            -err_detect ignore_err -fflags +genpts+igndts+discardcorrupt \
            $START_PARAM -i "$file" $CUT_PARAM \
            -vn -sn -map "$AUDIO_MAP" \
            -af "${DOWNMIX}aresample=async=1,highpass=f=40,loudnorm=I=-16:TP=-1.5:LRA=11:print_format=json" \
            -f null - 2>&1)

        MEAS_I=$(echo "$LN_JSON" | awk -F '"' '/input_i/ {print $4}')
        MEAS_TP=$(echo "$LN_JSON" | awk -F '"' '/input_tp/ {print $4}')
        MEAS_LRA=$(echo "$LN_JSON" | awk -F '"' '/input_lra/ {print $4}')
        MEAS_THRESH=$(echo "$LN_JSON" | awk -F '"' '/input_thresh/ {print $4}')
        MEAS_OFFSET=$(echo "$LN_JSON" | awk -F '"' '/target_offset/ {print $4}')

        if [ -n "$MEAS_I" ] && [ "$MEAS_I" != "N/A" ]; then
            echo "   -> Уровень дорожки: ${MEAS_I} LUFS (Offset: ${MEAS_OFFSET}). Линейный 2-pass режим."
            AF_BASE="${DOWNMIX}aresample=async=1,highpass=f=40,loudnorm=I=-16:TP=-1.5:LRA=11:measured_I=${MEAS_I}:measured_TP=${MEAS_TP}:measured_LRA=${MEAS_LRA}:measured_thresh=${MEAS_THRESH}:offset=${MEAS_OFFSET}:linear=true"
        else
            echo "   -> [Замер не удался] Fallback на 1-проходный режим..."
            AF_BASE="${DOWNMIX}aresample=async=1,highpass=f=40,loudnorm=I=-16:TP=-1.5:LRA=11:linear=true"
        fi

        local VF_FILTER="setpts=PTS-STARTPTS,${VF_BASE}"
        local AF_FILTER="${AF_BASE}"
        local IS_ENOUGH_LEN FADE_OUT_START

        IS_ENOUGH_LEN=$(LC_NUMERIC=C awk "BEGIN {print ($PLAY_DUR > ($FADE_DUR * 2) && $FADE_DUR > 0) ? 1 : 0}")
        if [ "$IS_ENOUGH_LEN" -eq 1 ]; then
            FADE_OUT_START=$(LC_NUMERIC=C awk "BEGIN {printf \"%.3f\", $PLAY_DUR - $FADE_DUR}")
            if [ "$CUT_START" -gt 0 ]; then
                VF_FILTER="${VF_FILTER},fade=t=in:st=0:d=${FADE_DUR}"
                AF_FILTER="${AF_FILTER},afade=t=in:st=0:d=${FADE_DUR}"
            fi
            VF_FILTER="${VF_FILTER},fade=t=out:st=${FADE_OUT_START}:d=${FADE_DUR}"
            AF_FILTER="${AF_FILTER},afade=t=out:st=${FADE_OUT_START}:d=${FADE_DUR}"
        fi
        VF_FILTER="${VF_FILTER},format=yuv420p10le"

        nice -n 19 ffmpeg -hide_banner -loglevel error -stats \
            -err_detect ignore_err \
            -fflags +genpts+igndts+discardcorrupt \
            $START_PARAM -i "$file" $CUT_PARAM \
            -map 0:v:0 -map "$AUDIO_MAP" \
            -vf "$VF_FILTER" \
            -af "$AF_FILTER" \
            -c:v libx265 -crf 22 -preset slow \
            -x265-params "no-sao=1:aq-mode=3:keyint=100:min-keyint=25" \
            -pix_fmt yuv420p10le \
            -c:a aac -b:a 192k -ac 2 -ar 48000 \
            -metadata title="$name" \
            -metadata:s:a:0 language=rus \
            -metadata:s:a:0 title="Русский (Стерео)" \
            -movflags +faststart \
            "ready/${name}.mp4"
    done

    echo ""
    echo "==================================================="
    echo "   ГОТОВО! Файлы сохранены в папку ready"
    echo "==================================================="
}

# ==============================================================================
# ПРЕСЕТ 3: OLD / РЕТРО-КИНО ДО 90-Х (serialB-Old.sh)
# ==============================================================================
encode_old() {
    echo "==================================================="
    echo "   Универсальный архивный кодировщик кино (Old)"
    echo "   [5-Point CropDetect // -16 LUFS 2-Pass // H.265]"
    echo "   [Обрезка: старт ${CUT_START}с // конец ${CUT_END}с]"
    echo "==================================================="
    echo ""

    local FADE_DUR=${FADE_DUR:-1.5}
    mkdir -p "ready"

    for file in *.mkv *.mp4 *.avi *.mov *.wmv *.webm *.ts *.m2ts; do
        [ -f "$file" ] || continue
        local name="${file%.*}"
        echo ""
        echo "=========================================================="
        echo "[Обработка]: $file ..."

        local TOTAL_SEC SRC_W SRC_H
        TOTAL_SEC=$(get_duration_format_first "$file")
        SRC_W=$(ffprobe -v error -select_streams v:0 -show_entries stream=width -of default=noprint_wrappers=1:nokey=1 "$file")
        SRC_H=$(ffprobe -v error -select_streams v:0 -show_entries stream=height -of default=noprint_wrappers=1:nokey=1 "$file")

        if [ -z "$SRC_W" ] || [ -z "$SRC_H" ]; then
            echo "   [Ошибка] Не удалось определить разрешение видеопотока, пропуск."
            continue
        fi

        echo "   -> Исходное разрешение: ${SRC_W}x${SRC_H} | Длительность: ${TOTAL_SEC}с"

        # 2. Адаптивный 5-точечный сканер полей (cropdetect по 4 сторонам)
        local CROP_FILTER=""
        if [ "$TOTAL_SEC" -gt 60 ]; then
            local MAX_W=0 MAX_H=0 BEST_X=0 BEST_Y=0 VALID_POINTS=0
            local P_RATIO POS DET CW CH CX CY DIFF_W DIFF_H FINAL_W FINAL_X FINAL_H FINAL_Y

            for P_RATIO in 15 30 50 70 85; do
                POS=$(( TOTAL_SEC * P_RATIO / 100 ))
                DET=$(ffmpeg -hide_banner -nostdin -ss "$POS" -i "$file" -vframes 100 \
                    -vf "cropdetect=24:2:0" -f null - 2>&1 | awk -F 'crop=' '/crop=/ {print $2}' | tail -n 1)

                if [ -n "$DET" ]; then
                    CW=$(echo "$DET" | cut -d':' -f1)
                    CH=$(echo "$DET" | cut -d':' -f2)
                    CX=$(echo "$DET" | cut -d':' -f3)
                    CY=$(echo "$DET" | cut -d':' -f4)

                    if [ -n "$CW" ] && [ -n "$CH" ] && [ "$CW" -gt $((SRC_W / 2)) ] && [ "$CH" -gt $((SRC_H / 2)) ]; then
                        if [ "$CW" -gt "$MAX_W" ]; then
                            MAX_W=$CW
                            BEST_X=$CX
                        fi
                        if [ "$CH" -gt "$MAX_H" ]; then
                            MAX_H=$CH
                            BEST_Y=$CY
                        fi
                        ((VALID_POINTS++))
                    fi
                fi
            done

            DIFF_W=$((SRC_W - MAX_W))
            DIFF_H=$((SRC_H - MAX_H))

            if [ "$VALID_POINTS" -ge 2 ] && { [ "$DIFF_W" -ge 4 ] || [ "$DIFF_H" -ge 4 ]; }; then
                if [ "$DIFF_W" -ge 4 ]; then
                    FINAL_W=$(( (MAX_W / 2) * 2 ))
                    FINAL_X=$(( (BEST_X / 2) * 2 ))
                else
                    FINAL_W=$SRC_W
                    FINAL_X=0
                fi

                if [ "$DIFF_H" -ge 4 ]; then
                    FINAL_H=$(( (MAX_H / 2) * 2 ))
                    FINAL_Y=$(( (BEST_Y / 2) * 2 ))
                else
                    FINAL_H=$SRC_H
                    FINAL_Y=0
                fi

                if [ "$FINAL_W" -ne "$SRC_W" ] || [ "$FINAL_H" -ne "$SRC_H" ]; then
                    CROP_FILTER="crop=${FINAL_W}:${FINAL_H}:${FINAL_X}:${FINAL_Y},"
                    echo "   -> [КРОП НАЙДЕН]: Срезаем до ${FINAL_W}x${FINAL_H} (X:${FINAL_X}, Y:${FINAL_Y})"
                else
                    echo "   -> [ЧИСТЫЙ КАДР]: Полей нет, кроп не требуется."
                fi
            else
                echo "   -> [ЧИСТЫЙ КАДР]: Полей нет (DIFF_W=${DIFF_W}px, DIFF_H=${DIFF_H}px), кроп не требуется."
            fi
        fi

        # 3. Субтитры и аудиодорожка
        local SUB_FILTER AUDIO_MAP
        SUB_FILTER=$(find_subtitles_standard "$file" "$name" "$CUT_START" 0)
        AUDIO_MAP=$(select_rus_audio "$file" 0)

        # 4. Расчет таймингов
        local START_PARAM="" CUT_PARAM="" PLAY_DUR
        if [ "$TOTAL_SEC" -gt "$((CUT_START + CUT_END))" ] && [ "$((CUT_START + CUT_END))" -gt 0 ]; then
            PLAY_DUR=$((TOTAL_SEC - CUT_START - CUT_END))
            [ "$CUT_START" -gt 0 ] && START_PARAM="-ss $CUT_START"
            [ "$CUT_END" -gt 0 ] && CUT_PARAM="-t $PLAY_DUR"
        else
            PLAY_DUR=$TOTAL_SEC
        fi

        # 5. Деинтерлейс bwdif + строгий паддинг в 1280x720
        local VF_BASE="${SUB_FILTER}${CROP_FILTER}bwdif=mode=send_field:parity=auto:deint=interlaced,scale=w=1280:h=720:force_original_aspect_ratio=decrease:force_divisible_by=2,pad=1280:720:(1280-iw)/2:(720-ih)/2:color=black,setsar=1"

        local CHANNELS DOWNMIX=""
        CHANNELS=$(ffprobe -v error -select_streams "$AUDIO_MAP" -show_entries stream=channels -of csv=p=0 "$file" 2>/dev/null | head -n 1)
        CHANNELS=${CHANNELS:-2}
        if [ "$CHANNELS" -gt 2 ]; then
            echo "   -> Дорожка $CHANNELS ch (многоканал). Включаем стерео даунмикс..."
            DOWNMIX="pan=stereo|c0=FL+0.707*FC+0.707*BL|c1=FR+0.707*FC+0.707*BR,"
        fi

        echo "   -> Замер громкости EBU R128 (-16 LUFS)..."
        local LN_JSON MEAS_I MEAS_TP MEAS_LRA MEAS_THRESH MEAS_OFFSET AF_BASE
        LN_JSON=$(ffmpeg -nostdin -hide_banner \
            -err_detect ignore_err -fflags +genpts+igndts+discardcorrupt \
            $START_PARAM -i "$file" $CUT_PARAM \
            -vn -sn -map "$AUDIO_MAP" \
            -af "${DOWNMIX}aresample=async=1,highpass=f=40,loudnorm=I=-16:TP=-1.5:LRA=11:print_format=json" \
            -f null - 2>&1)

        MEAS_I=$(echo "$LN_JSON" | awk -F '"' '/input_i/ {print $4}')
        MEAS_TP=$(echo "$LN_JSON" | awk -F '"' '/input_tp/ {print $4}')
        MEAS_LRA=$(echo "$LN_JSON" | awk -F '"' '/input_lra/ {print $4}')
        MEAS_THRESH=$(echo "$LN_JSON" | awk -F '"' '/input_thresh/ {print $4}')
        MEAS_OFFSET=$(echo "$LN_JSON" | awk -F '"' '/target_offset/ {print $4}')

        if [ -n "$MEAS_I" ] && [ "$MEAS_I" != "N/A" ]; then
            echo "   -> Уровень звука: ${MEAS_I} LUFS. Точный 2-pass режим."
            AF_BASE="${DOWNMIX}aresample=async=1,highpass=f=40,loudnorm=I=-16:TP=-1.5:LRA=11:measured_I=${MEAS_I}:measured_TP=${MEAS_TP}:measured_LRA=${MEAS_LRA}:measured_thresh=${MEAS_THRESH}:offset=${MEAS_OFFSET}:linear=true"
        else
            echo "   -> Fallback на 1-проходный loudnorm..."
            AF_BASE="${DOWNMIX}aresample=async=1,highpass=f=40,loudnorm=I=-16:TP=-1.5:LRA=11:linear=true"
        fi

        local VF_FILTER="setpts=PTS-STARTPTS,${VF_BASE}"
        local AF_FILTER="${AF_BASE}"
        local IS_ENOUGH_LEN FADE_OUT_START

        IS_ENOUGH_LEN=$(LC_NUMERIC=C awk "BEGIN {print ($PLAY_DUR > ($FADE_DUR * 2) && $FADE_DUR > 0) ? 1 : 0}")
        if [ "$IS_ENOUGH_LEN" -eq 1 ]; then
            FADE_OUT_START=$(LC_NUMERIC=C awk "BEGIN {printf \"%.3f\", $PLAY_DUR - $FADE_DUR}")
            if [ "$CUT_START" -gt 0 ]; then
                VF_FILTER="${VF_FILTER},fade=t=in:st=0:d=${FADE_DUR}"
                AF_FILTER="${AF_FILTER},afade=t=in:st=0:d=${FADE_DUR}"
            fi
            VF_FILTER="${VF_FILTER},fade=t=out:st=${FADE_OUT_START}:d=${FADE_DUR}"
            AF_FILTER="${AF_FILTER},afade=t=out:st=${FADE_OUT_START}:d=${FADE_DUR}"
        fi
        VF_FILTER="${VF_FILTER},format=yuv420p10le"

        nice -n 19 ffmpeg -hide_banner -loglevel error -stats \
            -err_detect ignore_err \
            -fflags +genpts+igndts+discardcorrupt \
            $START_PARAM -i "$file" $CUT_PARAM \
            -map 0:v:0 -map "$AUDIO_MAP" \
            -vf "$VF_FILTER" \
            -af "$AF_FILTER" \
            -c:v libx265 -crf 23 -preset medium \
            -x265-params "sao=1:aq-mode=1:keyint=100:min-keyint=25" \
            -pix_fmt yuv420p10le \
            -c:a aac -b:a 192k -ac 2 -ar 48000 \
            -metadata title="$name" \
            -metadata:s:a:0 language=rus \
            -metadata:s:a:0 title="Русский (Стерео)" \
            -movflags +faststart \
            "ready/${name}.mp4"
    done

    echo ""
    echo "==================================================="
    echo "   ГОТОВО! Все фильмы обработаны и сложены в ready/"
    echo "==================================================="
}

# ==============================================================================
# ПРЕСЕТ 4: MULT / АНИМАЦИЯ (MultB-Ok.sh)
# ==============================================================================
encode_mult() {
    echo "==================================================="
    echo "   Сжатие мультфильмов H.265 10-bit [CRF 23 Animation]"
    echo "   [Обрезка: старт ${CUT_START}с // конец ${CUT_END}с]"
    echo "==================================================="
    echo ""

    local FADE_DUR=${FADE_DUR:-1.5}
    mkdir -p "ready"

    for file in *.mkv *.mp4 *.avi *.mov *.wmv *.webm *.ts *.m2ts; do
        [ -f "$file" ] || continue
        local name="${file%.*}"
        echo "[Обработка]: $file ..."

        # 1. Длительность и высота исходника
        local TOTAL_SEC SRC_H
        TOTAL_SEC=$(get_duration_format_first "$file")
        SRC_H=$(ffprobe -v error -select_streams v:0 -show_entries stream=height -of default=noprint_wrappers=1:nokey=1 "$file" | head -n 1)
        [ -z "$SRC_H" ] || [ "$SRC_H" = "N/A" ] && SRC_H=0

        # 2. Безопасный поиск рамок ТОЛЬКО сверху и снизу
        local CROP_FILTER=""
        if [ "$TOTAL_SEC" -gt 30 ] && [ "$SRC_H" -gt 0 ]; then
            local BEST_H=0 BEST_Y=0 P_RATIO POS DET CH CY MAX_SAFE_H
            for P_RATIO in 1 3 5 7 9; do
                POS=$(( TOTAL_SEC * P_RATIO / 10 ))
                DET=$(ffmpeg -hide_banner -ss "$POS" -i "$file" -vframes 40 -vf "cropdetect=16:2:0" -f null - 2>&1 | awk -F 'crop=' '/crop=/ {print $2}' | tail -n 1)
                if [ -n "$DET" ]; then
                    CH=$(echo "$DET" | cut -d':' -f2)
                    CY=$(echo "$DET" | cut -d':' -f4)
                    if [ -n "$CH" ] && [ "$CH" -gt "$BEST_H" ]; then
                        BEST_H=$CH
                        BEST_Y=$CY
                    fi
                fi
            done

            MAX_SAFE_H=$((SRC_H - 2))
            if [ "$BEST_H" -gt 0 ] && [ "$BEST_H" -le "$MAX_SAFE_H" ]; then
                CROP_FILTER="crop=in_w:${BEST_H}:0:${BEST_Y},"
                echo "   -> Срезаем запеченные полосы: ${BEST_H}px (ширина 100% не тронута)"
            fi
        fi

        # 3. Поиск субтитров с автоопределением кодировки (UTF-8 / cp1251)
        local SUB_FILTER="" EXT_SUB="" ext
        for ext in \
            "sub.rus.forced" \
            "sub.rus.forced.srt" \
            "sub.rus.forced.ass" \
            "rus.forced.srt" \
            "rus.forced.ass" \
            "forced.srt" \
            "forced.ass" \
            "rus.signs.srt" \
            "rus.signs.ass" \
            "signs.srt" \
            "signs.ass" \
            "rus.srt" \
            "rus.ass" \
            "srt" \
            "ass"
        do
            if [ -f "${name}.${ext}" ]; then
                EXT_SUB="${name}.${ext}"
                break
            fi
        done

        if [ -z "$EXT_SUB" ]; then
            EXT_SUB=$(find . -maxdepth 1 -type f \( -iname "${name}*.srt" -o -iname "${name}*.ass" \) 2>/dev/null | head -n 1)
            EXT_SUB="${EXT_SUB#./}"
        fi

        if [ -n "$EXT_SUB" ] && [ -f "$EXT_SUB" ]; then
            local ENC_PARAM="" ENC SUB_EXT TMP_SUB
            if command -v uchardet >/dev/null 2>&1; then
                ENC=$(uchardet "$EXT_SUB")
                [ "$ENC" = "UTF-8" ] || ENC_PARAM=":charenc=cp1251"
            elif command -v file >/dev/null 2>&1; then
                if file -bi "$EXT_SUB" | grep -qv "utf-8"; then
                    ENC_PARAM=":charenc=cp1251"
                fi
            else
                ENC_PARAM=":charenc=cp1251"
            fi

            SUB_EXT="${EXT_SUB##*.}"
            TMP_SUB="ready/temp_track.${SUB_EXT}"
            cp -f "$EXT_SUB" "$TMP_SUB"

            if [ "$CUT_START" -gt 0 ]; then
                SUB_FILTER="setpts=PTS+(${CUT_START}/TB),subtitles=${TMP_SUB}${ENC_PARAM},setpts=PTS-STARTPTS,"
            else
                SUB_FILTER="subtitles=${TMP_SUB}${ENC_PARAM},"
            fi
            echo "   -> Найдены внешние субтитры: $EXT_SUB (вшиваем с синхронизацией)..."
        else
            local SUB_INDEX TMP_VID
            SUB_INDEX=$(ffprobe -v error -select_streams s -show_entries stream=index:stream_disposition=forced:stream_tags=language,title -of compact=p=0:nk=1 "$file" 2>/dev/null | awk -F'|' '
            BEGIN { IGNORECASE=1 }
            {
                line = $0;
                is_forced = (line ~ /disposition:forced=1/ || line ~ /forced/ || line ~ /надпис/ || line ~ /форс/ || line ~ /sign/ || line ~ /иноязыч/ || line ~ /вставочн/ || line ~ /второстепен/);
                is_eng = (line ~ /tag:language=eng/ && line !~ /rus/ && line !~ /рус/);

                if (is_forced && !is_eng) {
                    print NR-1;
                    exit;
                }
            }')

            if [ -n "$SUB_INDEX" ]; then
                TMP_VID="ready/temp_input.${file##*.}"
                ln -sf "$file" "$TMP_VID" 2>/dev/null || cp -s "$file" "$TMP_VID" 2>/dev/null || TMP_VID="$file"

                if [ "$CUT_START" -gt 0 ]; then
                    SUB_FILTER="setpts=PTS+(${CUT_START}/TB),subtitles=${TMP_VID}:si=${SUB_INDEX},setpts=PTS-STARTPTS,"
                else
                    SUB_FILTER="subtitles=${TMP_VID}:si=${SUB_INDEX},"
                fi
                echo "   -> Вшиваем встроенные форсированные субтитры (дорожка #${SUB_INDEX})..."
            fi
        fi

        # 3.1. Выбор русской аудиодорожки
        local AUDIO_MAP
        AUDIO_MAP=$(select_rus_audio "$file" 1)

        # 4. Расчет таймингов
        local START_PARAM="" CUT_PARAM="" PLAY_DUR
        if [ "$TOTAL_SEC" -gt "$((CUT_START + CUT_END))" ] && [ "$((CUT_START + CUT_END))" -gt 0 ]; then
            PLAY_DUR=$((TOTAL_SEC - CUT_START - CUT_END))
            [ "$CUT_START" -gt 0 ] && START_PARAM="-ss $CUT_START"
            [ "$CUT_END" -gt 0 ] && CUT_PARAM="-t $PLAY_DUR"
        else
            PLAY_DUR=$TOTAL_SEC
        fi

        # 5. Строгий паддинг 1280x720 и 2-проходный EBU R128 (-16 LUFS)
        local VF_BASE="${SUB_FILTER}${CROP_FILTER}setsar=1,scale=1280:720:force_original_aspect_ratio=decrease,pad=1280:720:(ow-iw)/2:(oh-ih)/2:black,setdar=16/9"

        echo "    -> Замер громкости мульта EBU R128 (-16 LUFS)..."
        local LN_JSON MEAS_I MEAS_TP MEAS_LRA MEAS_THRESH MEAS_OFFSET AF_BASE
        LN_JSON=$(ffmpeg -nostdin -hide_banner \
            -err_detect ignore_err -fflags +genpts+igndts+discardcorrupt \
            $START_PARAM -i "$file" $CUT_PARAM \
            -vn -sn \
            -af "aresample=async=1000:first_pts=0,loudnorm=I=-16:TP=-1.5:LRA=11:print_format=json" \
            -f null - 2>&1)

        MEAS_I=$(echo "$LN_JSON" | awk -F '"' '/input_i/ {print $4}')
        MEAS_TP=$(echo "$LN_JSON" | awk -F '"' '/input_tp/ {print $4}')
        MEAS_LRA=$(echo "$LN_JSON" | awk -F '"' '/input_lra/ {print $4}')
        MEAS_THRESH=$(echo "$LN_JSON" | awk -F '"' '/input_thresh/ {print $4}')
        MEAS_OFFSET=$(echo "$LN_JSON" | awk -F '"' '/target_offset/ {print $4}')

        if [ -n "$MEAS_I" ] && [ "$MEAS_I" != "N/A" ]; then
            echo "    -> Уровень дорожки: ${MEAS_I} LUFS (Offset: ${MEAS_OFFSET}). Линейный режим."
            AF_BASE="aresample=async=1000:first_pts=0,loudnorm=I=-16:TP=-1.5:LRA=11:measured_I=${MEAS_I}:measured_TP=${MEAS_TP}:measured_LRA=${MEAS_LRA}:measured_thresh=${MEAS_THRESH}:offset=${MEAS_OFFSET}:linear=true"
        else
            echo "    -> [Замер не удался] Fallback на 1 проход..."
            AF_BASE="aresample=async=1000:first_pts=0,loudnorm=I=-16:TP=-1.5:LRA=11:linear=true"
        fi

        # 6. Сборка фейдов
        local VF_FILTER="setpts=PTS-STARTPTS,${VF_BASE}"
        local AF_FILTER="asetpts=PTS-STARTPTS,${AF_BASE}"
        local IS_ENOUGH_LEN FADE_OUT_START

        IS_ENOUGH_LEN=$(LC_NUMERIC=C awk "BEGIN {print ($PLAY_DUR > ($FADE_DUR * 2) && $FADE_DUR > 0) ? 1 : 0}")
        if [ "$IS_ENOUGH_LEN" -eq 1 ]; then
            FADE_OUT_START=$(LC_NUMERIC=C awk "BEGIN {printf \"%.3f\", $PLAY_DUR - $FADE_DUR}")
            if [ "$CUT_START" -gt 0 ]; then
                VF_FILTER="${VF_FILTER},fade=t=in:st=0:d=${FADE_DUR}"
                AF_FILTER="afade=t=in:st=0:d=${FADE_DUR},${AF_FILTER}"
            fi
            VF_FILTER="${VF_FILTER},fade=t=out:st=${FADE_OUT_START}:d=${FADE_DUR}"
            AF_FILTER="${AF_FILTER},afade=t=out:st=${FADE_OUT_START}:d=${FADE_DUR}"
        fi
        VF_FILTER="${VF_FILTER},format=yuv420p10le"

        # 7. Кодирование H.265 10-bit с -tune animation
        nice -n 19 ffmpeg -hide_banner -loglevel error -stats \
            -err_detect ignore_err \
            -fflags +genpts+igndts+discardcorrupt \
            $START_PARAM -i "$file" $CUT_PARAM \
            -map 0:v:0 -map "$AUDIO_MAP" \
            -vf "$VF_FILTER" \
            -af "$AF_FILTER" \
            -c:v libx265 -crf 23 -preset slow -tune animation \
            -pix_fmt yuv420p10le \
            -c:a aac -b:a 192k -ac 2 -ar 48000 \
            -movflags +faststart \
            "ready/${name}.mp4"

        rm -f "ready/temp_track."* "ready/temp_input."*
    done

    echo ""
    echo "==================================================="
    echo "    ВСЁ ГОТОВО! Пережатые файлы находятся в папке ready"
    echo "==================================================="
}

# ==============================================================================
# ПРЕСЕТ 5: MUSIC / КЛИПЫ И КОНЦЕРТЫ (MusicB.sh)
# ==============================================================================
encode_music() {
    echo "==================================================="
    echo "   Metal Clips: 720p H.265 10-bit + Studio Audio  - crf 20 - Клипы "
    echo "   [-14 LUFS Linear 2-Pass // Pure 16:9 + Fades]  - crf 21 - Концерты "
    echo "   [Обрезка: старт ${CUT_START}с // конец ${CUT_END}с]"
    echo "==================================================="
    echo ""

    local FADE_DUR=${FADE_DUR:-1.5}
    local OUT_RES="1280:720"
    mkdir -p "ready_music"

    for file in *.mkv *.mp4 *.avi *.mov *.wmv *.webm *.mpg *.ts *.m2ts; do
        [ -f "$file" ] || continue
        local name="${file%.*}"

        if [ -f "ready_music/${name}.mp4" ]; then
            echo "[Пропуск]: ready_music/${name}.mp4 уже существует."
            continue
        fi

        echo ""
        echo "[Обработка]: $file ..."

        # 1. Определение длительности в секундах
        local TOTAL_SEC
        TOTAL_SEC=$(get_duration_stream_first "$file")

        # 2. Тайминги
        local START_PARAM="" CUT_PARAM="" PLAY_DUR
        if [ "$TOTAL_SEC" -gt "$((CUT_START + CUT_END))" ] && [ "$TOTAL_SEC" -gt 0 ]; then
            PLAY_DUR=$((TOTAL_SEC - CUT_START - CUT_END))
            [ "$CUT_START" -gt 0 ] && START_PARAM="-ss $CUT_START"
            CUT_PARAM="-t $PLAY_DUR"
        else
            PLAY_DUR=$TOTAL_SEC
            [ "$PLAY_DUR" -gt 0 ] && CUT_PARAM="-t $PLAY_DUR"
        fi

        # 3. Видеоряд: ровно 25 кадров, четные координаты под 720p
        local VF_BASE="fps=25,setsar=1,scale=${OUT_RES}:force_original_aspect_ratio=decrease:force_divisible_by=2,pad=${OUT_RES}:(ow-iw)/2:(oh-ih)/2:black,setdar=16/9"

        # 4. Проход 1: Замер звука строго по рабочему куску (-14 LUFS)
        echo "   -> Замер громкости EBU R128 (-14 LUFS)..."
        local LN_JSON MEAS_I MEAS_TP MEAS_LRA MEAS_THRESH MEAS_OFFSET AF_BASE
        LN_JSON=$(ffmpeg -nostdin -hide_banner \
            -err_detect ignore_err -fflags +genpts+igndts+discardcorrupt \
            $START_PARAM -i "$file" $CUT_PARAM \
            -vn -sn \
            -af "aresample=48000:async=1,highpass=f=30,loudnorm=I=-14:TP=-1.5:LRA=9:print_format=json" \
            -f null - 2>&1 | tail -n 25)

        MEAS_I=$(echo "$LN_JSON" | awk -F '"' '/input_i/ {print $4}')
        MEAS_TP=$(echo "$LN_JSON" | awk -F '"' '/input_tp/ {print $4}')
        MEAS_LRA=$(echo "$LN_JSON" | awk -F '"' '/input_lra/ {print $4}')
        MEAS_THRESH=$(echo "$LN_JSON" | awk -F '"' '/input_thresh/ {print $4}')
        MEAS_OFFSET=$(echo "$LN_JSON" | awk -F '"' '/target_offset/ {print $4}')

        # 5. Проход 2: Линейный звук без компрессии
        if [ -n "$MEAS_I" ] && [ "$MEAS_I" != "N/A" ]; then
            echo "   -> Исходный уровень: ${MEAS_I} LUFS. Линейное сведение в -14 LUFS."
            AF_BASE="aresample=48000:async=1,highpass=f=30,loudnorm=I=-14:TP=-1.5:LRA=9:measured_I=${MEAS_I}:measured_TP=${MEAS_TP}:measured_LRA=${MEAS_LRA}:measured_thresh=${MEAS_THRESH}:offset=${MEAS_OFFSET}:linear=true"
        else
            echo "   -> [Замер пропущен] Fallback на 1 проход..."
            AF_BASE="aresample=48000:async=1,highpass=f=30,loudnorm=I=-14:TP=-1.5:LRA=9:linear=true"
        fi

        # 6. Фейды
        local VF_FILTER="setpts=PTS-STARTPTS,${VF_BASE}"
        local AF_FILTER="asetpts=PTS-STARTPTS,${AF_BASE}"
        local FADE_OUT_START

        if [ "$PLAY_DUR" -gt 3 ]; then
            FADE_OUT_START=$(LC_NUMERIC=C awk "BEGIN {printf \"%.2f\", $PLAY_DUR - $FADE_DUR}")
            VF_FILTER="${VF_FILTER},fade=t=in:st=0:d=${FADE_DUR}"
            AF_FILTER="${AF_FILTER},afade=t=in:st=0:d=${FADE_DUR}"
            VF_FILTER="${VF_FILTER},fade=t=out:st=${FADE_OUT_START}:d=${FADE_DUR}"
            AF_FILTER="${AF_FILTER},afade=t=out:st=${FADE_OUT_START}:d=${FADE_DUR}"
        fi
        VF_FILTER="${VF_FILTER},format=yuv420p10le"

        # 7. Рендер в x265 (Closed GOP под HLS/UDP)
        nice -n 19 ffmpeg -nostdin -y -hide_banner -loglevel error -stats \
            -err_detect ignore_err \
            -fflags +genpts+igndts+discardcorrupt \
            $START_PARAM -i "$file" $CUT_PARAM \
            -map 0:v:0 -map 0:a:0 \
            -vf "$VF_FILTER" \
            -af "$AF_FILTER" \
            -c:v libx265 -crf 20 -preset slow \
            -x265-params "no-sao=1:aq-mode=3:aq-strength=1.0:keyint=100:min-keyint=25:no-open-gop=1" \
            -pix_fmt yuv420p10le \
            -c:a aac -b:a 320k -ac 2 -ar 48000 \
            -movflags +faststart \
            "ready_music/${name}.mp4"
    done

    echo ""
    echo "==================================================="
    echo "   ГОТОВО! Клипы сохранены в папку ready_music"
    echo "==================================================="
}

# ==============================================================================
# ВЫБОР ПРЕСЕТА И ОБРЕЗКИ (АРГУМЕНТЫ ИЛИ ИНТЕРАКТИВНОЕ МЕНЮ)
# Использование: ./encode.sh [preset] [cut_start] [cut_end]
# ==============================================================================
PRESET="$1"

if [ -z "$PRESET" ]; then
    echo "==================================================="
    echo "   Олень.ТВ — Подготовка медиатеки (H.265 10-bit)"
    echo "==================================================="
    echo "  1) syfy      — Сериалы Sci-Fi (CRF 21, VBV, автокроп верх/низ, -16 LUFS)"
    echo "  2) universal — Универсальный сериалы/кино (CRF 22, автокроп верх/низ, -16 LUFS)"
    echo "  3) old       — Ретро-кино до 90-х (CRF 23, bwdif, 5-point кроп, 720p, -16 LUFS)"
    echo "  4) mult      — Мультфильмы (CRF 23 animation, cp1251/UTF-8 сабы, 720p, -16 LUFS)"
    echo "  5) music     — Клипы и концерты (CRF 20, Closed GOP, 25fps, 720p, -14 LUFS)"
    echo "==================================================="
    read -p "Выберите пресет [1-5]: " PRESET
    read -p "Срезать в начале, сек [0]: " INPUT_START
    read -p "Срезать в конце, сек [0]: " INPUT_END
    CUT_START="${INPUT_START:-0}"
    CUT_END="${INPUT_END:-0}"
else
    CUT_START="${2:-${CUT_START:-0}}"
    CUT_END="${3:-${CUT_END:-0}}"
fi

if ! [[ "$CUT_START" =~ ^[0-9]+$ ]] || ! [[ "$CUT_END" =~ ^[0-9]+$ ]]; then
    echo "[Ошибка] Тайминги обрезки должны быть целыми числами >= 0."
    exit 1
fi

case "$PRESET" in
    1|syfy|SyFy|dark)
        encode_syfy
        ;;
    2|00|universal|all)
        encode_universal
        ;;
    3|old|Old)
        encode_old
        ;;
    4|mult|Mult)
        encode_mult
        ;;
    5|music|Music)
        encode_music
        ;;
    *)
        echo "Неизвестный пресет: '$PRESET'. Доступно: 1 (syfy), 2 (universal), 3 (old), 4 (mult), 5 (music)."
        exit 1
        ;;
esac

if [ -z "$1" ] && [ -t 0 ]; then
    read -p "Нажмите Enter для выхода..."
fi
