# OBS-Scripts

![Platform](https://img.shields.io/badge/platform-Windows-0078D6?logo=windows&logoColor=white)
[![Latest release](https://img.shields.io/github/v/release/Dulcet8721/OBS-Scripts?label=release&logo=github)](https://github.com/Dulcet8721/OBS-Scripts/releases/latest)
[![Downloads](https://img.shields.io/github/downloads/Dulcet8721/OBS-Scripts/total?label=downloads&logo=github)](https://github.com/Dulcet8721/OBS-Scripts/releases)
[![Documentation](https://img.shields.io/badge/docs-GitHub%20Wiki-181717?logo=github&logoColor=white)](../../wiki)  

Это набор Lua-скриптов для OBS Studio: сохранение частичных повторов, автоматическая сортировка файлов, визуальные и звуковые уведомления, сжатие видеофайлов через внешний FFmpeg, управление источниками, переключение видимости OBS по горячей клавише.

Все скрипты могут работать независимо, но некоторые вместе имеют интеграцию и образуют единую систему.

---

## Скрипты

### 💾 External FFmpeg Compress

**Возможности:**
- Сжатие видеофайлов программным кодировщиком `H.264` через FFmpeg `libx264`.
- Настройка степени сжатия CRF, выходного разрешения и частоты кадров. 
- Поддержка аппаратного ускорения декодирования.
- Интеграция с [Notifier](../../wiki/Notifier)

[Подробное описание External FFmpeg Compress →](../../wiki/External-FFmpeg-Compress)

---

### 🔔 Notifier

**Возможности:**
- Визуальные и звуковые уведомления сигнализирующие о сохранении файлов OBS.
- Настройка масштаба, позиции, длительности, звука и громкости уведомлений.
- Интеграция с [Partial Replay](../../wiki/Partial-Replay), [Trim Replay](../../wiki/Trim-Replay), [Smart File Organizer](../../wiki/Smart-File-Organizer) и [External FFmpeg Compress](../../wiki/External-FFmpeg-Compress).

[Подробное описание Notifier →](../../wiki/Notifier)

---

### 🎬 Partial Replay

**Возможности:**
- Создаёт до трёх дополнительных буферов повтора с настраиваемой длиной.
- Отдельные горячие клавиши для сохранения каждого буфера.
- Сброс буферов после сохранения для предотвращения наложения.
- Интеграция с [Smart File Organizer](../../wiki/Smart-File-Organizer) и [Notifier](../../wiki/Notifier).

[Подробное описание Partial Replay →](../../wiki/Partial-Replay)

---

### 📁 Smart File Organizer

**Возможности:**
- Автоматическое создание папок с именами игр.
- Автоматическая сортировка файлов OBS по папкам.
- Автоматическое разделение файла записи при смене фокуса с игры.
- Интеграция с [Partial Replay](../../wiki/Partial-Replay), [Trim Replay](../../wiki/Trim-Replay) и [Notifier](../../wiki/Notifier).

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

### 🎬 Trim Replay

**Возможности:**
- Позволяет сохранять клипы настраиваемой длины, которые являются частью основного буфера.
- Отдельные горячие клавиши для сохранения клипов.
- Обрезка файлов для предотвращения наложения.
- Интеграция с [Smart File Organizer](../../wiki/Smart-File-Organizer) и [Notifier](../../wiki/Notifier).

[Подробное описание Trim Replay →](../../wiki/Trim-Replay)

---

## Требования

| Скрипт | Минимальная версия OBS | Платформа |
| :--- | :--- | :--- |
| External FFmpeg Compress | 21.0.0+ | Windows |
| Notifier | 29.0.0+ | Windows |
| Partial Replay | 30.2.0+ | Windows |
| Smart File Organizer | 30.2.0+ | Windows |
| Source Switcher | 29.0.0+ | Windows |
| Toggle OBS UI | 21.0.0+ | Windows |
| Trim Replay | 33.0.0+ | Windows |

---

## Установка

1. Скачайте архив `OBS-Scripts.zip` из Releases.
2. Распакуйте архив в любую удобную папку.
3. Откройте OBS Studio.
4. В меню выберите **Сервис → Скрипты**.
5. Нажмите **«+»** и выберите нужный `.lua`-скрипт.
6. Прочитайте подробное описание скрипта и его настроек.
7. Настройте скрипт как вам удобно и используйте.

---
