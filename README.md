# OBS-Scripts

![Platform](https://img.shields.io/badge/platform-Windows-0078D6?logo=windows&logoColor=white)
[![Latest release](https://img.shields.io/github/v/release/Dulcet8721/OBS-Scripts?label=release&logo=github)](https://github.com/Dulcet8721/OBS-Scripts/releases/latest)
[![Downloads](https://img.shields.io/github/downloads/Dulcet8721/OBS-Scripts/total?label=downloads&logo=github)](https://github.com/Dulcet8721/OBS-Scripts/releases)
[![Documentation](https://img.shields.io/badge/docs-GitHub%20Wiki-181717?logo=github&logoColor=white)](../../wiki)  

Это набор Lua-скриптов для OBS Studio. С их помощью можно сохранять повторы разной длины, сортировать и сжимать видеофайлы, получать уведомления о сохранении файлов, переключать источники и скрывать окно OBS по горячей клавише.

Скрипты могут работать по отдельности, но при совместном использовании они дополняют друг друга и создают единую систему. Подробнее о том, как скрипты работают вместе, читайте на странице [Интеграция скриптов](../../wiki/Интеграция-скриптов).

---

## Скрипты

### 🎬 Better Partial Replay

**Возможности:**
- Сохранение до трёх частичных повторов настраиваемой длины из основного буфера повтора OBS.
- Отдельные горячие клавиши для сохранения каждого повтора.
- Защита от наложения повторов.
- Интеграция с [Smart File Organizer](../../wiki/Smart-File-Organizer) и [Notifier](../../wiki/Notifier).

[Подробное описание Better Partial Replay →](../../wiki/Better-Partial-Replay)

---

### 💾 External FFmpeg Compress

**Возможности:**
- Сжатие видеофайлов с помощью программных кодировщиков `x264` или `SVT-AV1` через внешний `ffmpeg.exe`.
- Настройка степени сжатия CRF, выходного разрешения и частоты кадров. 
- Поддержка аппаратного ускорения декодирования.
- Отображение прогресса, прошедшего и примерного оставшегося времени. Возможность отменить сжатие.
- Интеграция с [Notifier](../../wiki/Notifier).

[Подробное описание External FFmpeg Compress →](../../wiki/External-FFmpeg-Compress)

---

### 🔔 Notifier

**Возможности:**
- Визуальные и звуковые уведомления о сохранении записей, повторов и скриншотов OBS.
- Настройка масштаба, позиции, длительности, звука и громкости уведомлений.
- Интеграция с [Better Partial Replay](../../wiki/Better-Partial-Replay), [Smart File Organizer](../../wiki/Smart-File-Organizer) и [External FFmpeg Compress](../../wiki/External-FFmpeg-Compress).

[Подробное описание Notifier →](../../wiki/Notifier)

---

### 📁 Smart File Organizer

**Возможности:**
- Автоматическое создание папок с именами игр.
- Автоматическая сортировка файлов OBS по папкам.
- Автоматическое разделение записи при переключении между играми или при выходе на рабочий стол без остановки записи.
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
| Smart File Organizer | 30.0.0+ | Windows x64 |
| Source Switcher | 30.0.0+ | Windows x64 |
| Toggle OBS UI | 28.0.0+ | Windows x64 |

---

## Установка

1. Скачайте архив `OBS-Scripts.zip` из Releases.
2. Распакуйте архив в любую удобную папку. Сохраняйте DLL, EXE, локализации и звуки рядом с соответствующими скриптами. Для обновления закройте OBS и замените все используемые папки одновременно.
3. Откройте OBS Studio.
4. В меню выберите **Сервис → Скрипты**.
5. Нажмите **«+»** и выберите нужный `.lua`-скрипт.
6. Прочитайте подробное описание скрипта и его настроек в [GitHub Wiki](../../wiki).
7. Настройте скрипт, как вам удобно, и используйте.

---

## Сборка из исходников

Готовые сборки для Windows x64 включают нативные модули. В исходниках команды сборки приведены в начале соответствующих файлов.

| Скрипт | Исходники | Файл рядом со скриптом |
| --- | --- | --- |
| Better Partial Replay | BPRHelper.c | BPRHelper.dll |
| External FFmpeg Compress | EFCProgress.cpp | EFCProgress.dll |
| Notifier | MediaInfo.c | MediaInfo.exe |
| Smart File Organizer | FileMove.c и ../SceneWatch.c | SFOHelper.dll |
| Source Switcher | ../SceneWatch.c | SceneWatch.dll |
| Toggle OBS UI | ToggleUI.cpp | ToggleUI.dll |

Для C используется MSYS2 UCRT64, для C++ — MSVC x64 и Qt 6 из зависимостей целевой версии OBS. Сборка проверена в OBS Studio 33.1.0 с Qt 6.11.1. Для старых версий OBS может потребоваться пересборка модулей Qt с соответствующим SDK.
