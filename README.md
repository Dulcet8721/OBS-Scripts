# OBS-Scripts

![Platform](https://img.shields.io/badge/platform-Windows-0078D6?logo=windows&logoColor=white)
[![Latest release](https://img.shields.io/github/v/release/Dulcet8721/OBS-Scripts?label=release&logo=github)](https://github.com/Dulcet8721/OBS-Scripts/releases/latest)
[![Downloads](https://img.shields.io/github/downloads/Dulcet8721/OBS-Scripts/total?label=downloads&logo=github)](https://github.com/Dulcet8721/OBS-Scripts/releases)
[![Documentation](https://img.shields.io/badge/docs-GitHub%20Wiki-181717?logo=github&logoColor=white)](../../wiki)  

Это набор Lua-скриптов для OBS Studio: сохранение частичных повторов, автоматическая сортировка файлов, визуальные и звуковые уведомления, сжатие видеофайлов, управление источниками, переключение видимости OBS по горячей клавише.

Все скрипты могут работать независимо, но некоторые вместе имеют интеграцию и образуют единую систему.

---

## Скрипты

### 🎬 Better Partial Replay

**Возможности:**
- Три горячие клавиши сохраняют частичные повторы, четвёртая — основной повтор. Штатная клавиша OBS работает отдельно.
- Скрипт пишет выбранный отрезок из памяти без дочерних буферов, перекодирования и внешнего FFmpeg. Только частичные повторы получают суффикс `_30s`, `_60s` и т. п.
- Поддерживаются FLV, MKV, MPEG-TS, HLS, а также обычные, гибридные и фрагментированные MP4 и MOV. Для HLS храните плейлист `.m3u8` и одноимённый файл `.ts` вместе.
- Защита от наложения обрезает уже сохранённое начало по ближайшему предыдущему ключевому кадру. Если в начале есть уникальные кадры, весь отрезок сохраняется целиком.
- При выключении скрипт завершает уже начатые сохранения в фоне и освобождает память. Основной буфер OBS продолжает работать.
- Интеграция с [Smart File Organizer](../../wiki/Smart-File-Organizer) и [Notifier](../../wiki/Notifier) через общую память.

[Подробное описание Better Partial Replay →](../../wiki/Better-Partial-Replay)

**Переход с устаревших скриптов.** [Partial Replay](../../wiki/Partial-Replay) и [Trim Replay](../../wiki/Trim-Replay) перенесены в архив вики. Перед установкой Better Partial Replay выгрузите прежние скрипты, сохраните свои настройки длительности и назначьте горячие клавиши заново.

---

### 💾 Video Compress

**Возможности:**
- Сжатие видеофайлов в `H.264` программным кодировщиком `libx264` из комплекта OBS.
- Настройка степени сжатия CRF, выходного разрешения и частоты кадров. 
- Поддержка аппаратного ускорения декодирования.
- Интеграция с [Notifier](../../wiki/Notifier)

[Подробное описание Video Compress →](../../wiki/Video-Compress)

---

### 🔔 Notifier

**Возможности:**
- Визуальные и звуковые уведомления сигнализирующие о сохранении файлов OBS.
- Настройка масштаба, позиции, длительности, звука и громкости уведомлений.
- Интеграция с [Better Partial Replay](../../wiki/Better-Partial-Replay), [Smart File Organizer](../../wiki/Smart-File-Organizer) и [Video Compress](../../wiki/Video-Compress).

[Подробное описание Notifier →](../../wiki/Notifier)

---

### 📁 Smart File Organizer

**Возможности:**
- Автоматическое создание папок с именами игр.
- Автоматическая сортировка файлов OBS по папкам.
- Автоматическое разделение файла записи при смене фокуса с игры.
- Интеграция с [Better Partial Replay](../../wiki/Better-Partial-Replay) и [Notifier](../../wiki/Notifier).

[Подробное описание Smart File Organizer →](../../wiki/Smart-File-Organizer)

---

### 🔄 Source Switcher

**Возможности:**
- Автоматическое переключение источников.
- Автоматическое растягивание источников под размер сцены.
- Настройка черных списков процессов и сцен.
- Автоматическая проверка сигнала источника `захват экрана`.

[Подробное описание Source Switcher →](../../wiki/Source-Switcher)

---

### 👁️ Toggle OBS UI

**Возможности:**
- Переключение видимости главного окна OBS.
- Опциональное переключение видимости окна `Скрипты` вместе с главным окном.

[Подробное описание Toggle OBS UI →](../../wiki/Toggle-OBS-UI)

---

## Требования

| Скрипт | Минимальная версия OBS | Платформа |
| :--- | :--- | :--- |
| Better Partial Replay | 33.0.0+ | Windows |
| Video Compress | 33.0.0+ | Windows |
| Notifier | 29.0.0+ | Windows |
| Smart File Organizer | 30.2.0+ | Windows |
| Source Switcher | 29.0.0+ | Windows |
| Toggle OBS UI | 21.0.0+ | Windows |

---

## Установка

1. Скачайте архив `OBS-Scripts.zip` из Releases.
2. Распакуйте архив в любую удобную папку.
3. Откройте OBS Studio.
4. В меню выберите **Сервис → Скрипты**.
5. Нажмите **«+»** и выберите нужный `.lua`-скрипт. Рядом с `Better Partial Replay.lua` должен лежать файл `BPRHelper.dll`, с `Video Compress.lua` - `VideoCompress.exe`, а с `Notifier.lua` - `MediaInfo.exe` для определения длительности видео.
6. Прочитайте подробное описание скрипта и его настроек.
7. Настройте скрипт как вам удобно и используйте.

---
