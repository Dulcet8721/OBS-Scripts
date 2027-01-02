// MSVC x64, Qt 6 MSVC x64. Build from the x64 Native Tools prompt.
// cl /std:c++17 /Zc:__cplusplus /permissive- /O2 /MD /EHsc /LD /I"%QTDIR%\include" ToggleUI.cpp /link /LIBPATH:"%QTDIR%\lib" Qt6Widgets.lib Qt6Gui.lib Qt6Core.lib user32.lib
#include <windows.h>
#include <dwmapi.h>
#pragma comment(lib, "dwmapi.lib")
#include <QtCore/QPointer>
#include <QtCore/QTimer>
#include <QtGui/QAction>
#include <QtWidgets/QApplication>
#include <QtWidgets/QDialog>
#include <QtWidgets/QMainWindow>
#include <QtWidgets/QMenu>

template<class T> static T symbol(const wchar_t *module, const char *name)
{
    auto h = GetModuleHandleW(module);
    return h ? reinterpret_cast<T>(GetProcAddress(h, name)) : nullptr;
}

static QDialog *scriptsDialog()
{
    QDialog *found = nullptr;
    for (auto *w : QApplication::topLevelWidgets()) {
        auto *dialog = qobject_cast<QDialog *>(w);
        if (!dialog || !dialog->inherits("ScriptsTool") || dialog->objectName() != "ScriptsTool") continue;
        if (found) return nullptr;
        found = dialog;
    }
    return found;
}

static void showScripts(QMainWindow *main)
{
    if (auto *dialog = scriptsDialog()) {
        dialog->setWindowState(dialog->windowState() & ~Qt::WindowMinimized);
        dialog->show();
        dialog->raise();
        dialog->activateWindow();
        return;
    }
    // frontend-tools installs an unnamed QAction. Use the plugin's own translation.
    auto translate = symbol<bool (*)(const char *, const char **)>(L"frontend-tools.dll", "obs_module_get_string");
    const char *label = nullptr;
    auto *menu = main->findChild<QMenu *>("menuTools");
    if (!menu || !translate || !translate("Scripts", &label) || !label) return;
    QAction *action = nullptr;
    for (auto *a : menu->actions()) {
        if (a->parent() != menu || a->menu() || a->text() != QString::fromUtf8(label)) continue;
        if (action) return;
        action = a;
    }
    if (action && action->isEnabled()) action->trigger();
}

static void activate(HWND hwnd)
{
    if (GetForegroundWindow() == hwnd || SetForegroundWindow(hwnd)) return;

    // OBS global hotkeys can run while another process owns the input queue.
    const auto other = GetForegroundWindow();
    const auto thread = GetWindowThreadProcessId(other, nullptr);
    const auto current = GetCurrentThreadId();
    if (!thread || thread == current || IsHungAppWindow(other)) return;
    if (AttachThreadInput(current, thread, TRUE)) {
        BringWindowToTop(hwnd);
        SetForegroundWindow(hwnd);
        AttachThreadInput(current, thread, FALSE);
    }
}

static void foreground(QWidget *window)
{
    const auto hwnd = reinterpret_cast<HWND>(window->winId());
    window->raise();
    window->activateWindow();
    // HWND_TOP alone can leave a restored tray window behind ordinary windows.
    // Return it to the front of the normal band unless OBS is always on top.
    constexpr UINT flags = SWP_NOMOVE | SWP_NOSIZE | SWP_NOOWNERZORDER | SWP_NOACTIVATE;
    if (!(GetWindowLongPtrW(hwnd, GWL_EXSTYLE) & WS_EX_TOPMOST) &&
        SetWindowPos(hwnd, HWND_TOPMOST, 0, 0, 0, 0, flags)) {
        SetWindowPos(hwnd, HWND_NOTOPMOST, 0, 0, 0, 0, flags);
    }
    activate(hwnd);
}

// Accessed only by the Qt GUI thread.
static unsigned toggleSerial;
static HWND cloaked;

static void reveal()
{
    if (!cloaked) return;
    const BOOL off = FALSE;
    DwmSetWindowAttribute(cloaked, DWMWA_CLOAK, &off, sizeof(off));
    cloaked = nullptr;
}

static void toggle(bool scripts)
{
    auto getMain = symbol<void *(*)()>(L"obs-frontend-api.dll", "obs_frontend_get_main_window");
    if (!getMain || QApplication::activeModalWidget() || QCoreApplication::closingDown()) return;
    QPointer<QMainWindow> main = static_cast<QMainWindow *>(getMain());
    if (!main) return;
    const unsigned serial = ++toggleSerial;
    reveal();
    if (main->isVisible() && !main->isMinimized()) {
        if (scripts) {
            if (auto *dialog = scriptsDialog()) dialog->close();
        }
        if (main) main->showMinimized();
        return;
    }
    // Hide the unpainted frame before Qt changes visibility or window state.
    const auto handle = reinterpret_cast<HWND>(main->winId());
    const BOOL on = TRUE;
    if (SUCCEEDED(DwmSetWindowAttribute(handle, DWMWA_CLOAK, &on, sizeof(on))))
        cloaked = handle;

    // SetShowing restores the preview, tray state and child dialogs. OBS queues show().
    if (!main->isVisible() && main->isMinimized())
        main->setWindowState(main->windowState() & ~Qt::WindowMinimized);
    if (!main->isVisible() && main->metaObject()->indexOfSlot("SetShowing(bool)") >= 0)
        QMetaObject::invokeMethod(main.data(), "SetShowing", Qt::DirectConnection, Q_ARG(bool, true));
    else
        main->show();
    if (scripts) {
        if (auto *dialog = scriptsDialog(); dialog && dialog->isVisible()) dialog->close();
    }
    QMetaObject::invokeMethod(qApp, [main, scripts, serial] {
        if (serial != toggleSerial) return;
        if (!main || QCoreApplication::closingDown() || QApplication::activeModalWidget()) {
            reveal();
            return;
        }
        main->setWindowState(main->windowState() & ~Qt::WindowMinimized);
        main->show();
        const auto hwnd = reinterpret_cast<HWND>(main->winId());
        if (IsIconic(hwnd)) ShowWindow(hwnd, SW_RESTORE);
        main->update();
        // Keep cleanup independent of the Lua script and of the main widget's lifetime.
        QTimer::singleShot(cloaked ? 50 : 0, qApp, [main, serial] {
            if (serial != toggleSerial) return;
            reveal();
            if (main && main->isVisible() && !main->isMinimized() &&
                !QCoreApplication::closingDown() && !QApplication::activeModalWidget())
                foreground(main.data());
        });
        if (scripts && main) {
            // Let the taskbar restore animation finish before showing Scripts.
            QTimer::singleShot(200, main.data(), [main, serial] {
                if (!main || serial != toggleSerial || !main->isVisible() || main->isMinimized() ||
                    QCoreApplication::closingDown() || QApplication::activeModalWidget()) return;
                showScripts(main.data());
                if (auto *dialog = scriptsDialog(); dialog && dialog->isVisible())
                    foreground(dialog);
            });
        }
    }, Qt::QueuedConnection);
}

static bool pinModule()
{
    // Queued code must remain mapped even if Lua is reloaded before delivery.
    static const bool pinned = [] {
        HMODULE module = nullptr;
        return GetModuleHandleExW(GET_MODULE_HANDLE_EX_FLAG_FROM_ADDRESS | GET_MODULE_HANDLE_EX_FLAG_PIN,
                                  reinterpret_cast<LPCWSTR>(&pinModule), &module) != 0;
    }();
    return pinned;
}

extern "C" __declspec(dllexport) void toggle_obs_ui(int scripts)
{
    if (pinModule() && qApp)
        QMetaObject::invokeMethod(qApp, [scripts] { toggle(scripts != 0); }, Qt::QueuedConnection);
}

extern "C" __declspec(dllexport) void cancel_obs_ui()
{
    if (pinModule() && qApp)
        QMetaObject::invokeMethod(qApp, [] {
            ++toggleSerial;
            reveal();
        }, Qt::QueuedConnection);
}
