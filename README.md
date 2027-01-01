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
- Позволяет сохранять частичные повторы настраиваемой длины, которые являются частью основного буфера.
- Отдельные горячие клавиши для сохранения каждого повтора.
- Защита от наложения уже сохранённых кадров в сохраняемых подряд повторах.
- Интеграция с [Smart File Organizer](../../wiki/Smart-File-Organizer) и [Notifier](../../wiki/Notifier).

[Подробное описание Better Partial Replay →](../../wiki/Better-Partial-Replay)

---

### 💾 External FFmpeg Compress

**Возможности:**
- Сжатие видеофайлов в `H.264` через `x264` или `AV1` через `SVT-AV1` в зависимости от выбранной сборки `ffmpeg.exe`.
- Настройка степени сжатия CRF, выходного разрешения и частоты кадров. 
- Поддержка аппаратного ускорения декодирования.
- Отображение прогресса, прошедшего и примерного оставшегося времени. Возможность отменить сжатие.
- Интеграция с [Notifier](../../wiki/Notifier).

[Подробное описание External FFmpeg Compress →](../../wiki/External-FFmpeg-Compress)

---

### 🔔 Notifier

**Возможности:**
- Визуальные и звуковые уведомления, сигнализирующие о сохранении файлов OBS.
- Настройка масштаба, позиции, длительности, звука и громкости уведомлений.
- Интеграция с [Better Partial Replay](../../wiki/Better-Partial-Replay), [Smart File Organizer](../../wiki/Smart-File-Organizer) и [External FFmpeg Compress](../../wiki/External-FFmpeg-Compress).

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
| Better Partial Replay | 33.0.0+ | Windows x64 |
| External FFmpeg Compress | 32.2.0+ | Windows x64 |
| Notifier | 32.2.0+ | Windows x64 |
| Smart File Organizer | 30.0.0+ | Windows |
| Source Switcher | 30.0.0+ | Windows |
| Toggle OBS UI | 28.0.0+ | Windows x64 |

---

## Установка

1. Скачайте архив `OBS-Scripts.zip` из Releases.
2. Распакуйте архив в любую удобную папку.
3. Откройте OBS Studio.
4. В меню выберите **Сервис → Скрипты**.
5. Нажмите **«+»** и выберите нужный `.lua`-скрипт.
6. Прочитайте подробное описание скрипта и его настроек.
7. Настройте скрипт, как вам удобно, и используйте.

---
