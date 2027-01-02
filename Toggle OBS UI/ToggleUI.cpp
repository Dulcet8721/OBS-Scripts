// MSVC x64, Qt 6 MSVC x64. Build from the x64 Native Tools prompt.
// cl /std:c++17 /Zc:__cplusplus /permissive- /O2 /MD /EHsc /LD /I"%QTDIR%\include" ToggleUI.cpp /link /LIBPATH:"%QTDIR%\lib" Qt6Widgets.lib Qt6Gui.lib Qt6Core.lib user32.lib
#include <windows.h>
#include <QtCore/QPointer>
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

static void toggle(bool scripts)
{
    auto getMain = symbol<void *(*)()>(L"obs-frontend-api.dll", "obs_frontend_get_main_window");
    if (!getMain || QApplication::activeModalWidget() || QCoreApplication::closingDown()) return;
    QPointer<QMainWindow> main = static_cast<QMainWindow *>(getMain());
    if (!main) return;
    if (main->isVisible() && !main->isMinimized()) {
        if (scripts) {
            if (auto *dialog = scriptsDialog()) dialog->close();
        }
        if (main) main->showMinimized();
        return;
    }
    // SetShowing restores the preview, tray state and child dialogs. OBS queues show().
    if (!main->isVisible() && main->metaObject()->indexOfSlot("SetShowing(bool)") >= 0)
        QMetaObject::invokeMethod(main.data(), "SetShowing", Qt::DirectConnection, Q_ARG(bool, true));
    else
        main->show();
    QMetaObject::invokeMethod(main.data(), [main, scripts] {
        if (!main || QCoreApplication::closingDown() || QApplication::activeModalWidget()) return;
        main->setWindowState(main->windowState() & ~Qt::WindowMinimized);
        main->show();
        main->raise();
        main->activateWindow();
        SetForegroundWindow(reinterpret_cast<HWND>(main->winId()));
        if (scripts) showScripts(main.data());
    }, Qt::QueuedConnection);
}

extern "C" __declspec(dllexport) void toggle_obs_ui(int scripts)
{
    // Queued code must remain mapped even if Lua is reloaded before delivery.
    static const bool pinned = [] {
        HMODULE module = nullptr;
        return GetModuleHandleExW(GET_MODULE_HANDLE_EX_FLAG_FROM_ADDRESS | GET_MODULE_HANDLE_EX_FLAG_PIN,
                                  reinterpret_cast<LPCWSTR>(&toggle_obs_ui), &module) != 0;
    }();
    if (pinned && qApp)
        QMetaObject::invokeMethod(qApp, [scripts] { toggle(scripts != 0); }, Qt::QueuedConnection);
}
