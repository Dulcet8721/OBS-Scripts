// MSVC x64, Qt 6 MSVC x64. Run in the x64 Native Tools prompt with QTDIR set.
// cl /std:c++17 /Zc:__cplusplus /permissive- /O2 /MD /EHsc /LD /I"%QTDIR%\include" EFCProgress.cpp /link /LIBPATH:"%QTDIR%\lib" Qt6Widgets.lib Qt6Gui.lib Qt6Core.lib

#include <windows.h>
#include <QtCore/QPointer>
#include <QtWidgets/QApplication>
#include <QtWidgets/QFormLayout>
#include <QtWidgets/QDialog>
#include <QtWidgets/QGroupBox>
#include <QtWidgets/QProgressBar>
#include <QtWidgets/QPushButton>

static QGroupBox *compressionGroup(const QString &group)
{
    // OBS recreates the properties when the selected script changes.
    static QPointer<QGroupBox> current;
    // A probe or encode can finish while ScriptsTool is hidden in the tray.
    if (current && current->title() == group && current->isVisibleTo(current->window())) return current;
    for (QWidget *widget : QApplication::allWidgets()) {
        auto box = qobject_cast<QGroupBox *>(widget);
        if (box && box->title() == group && box->window()->inherits("ScriptsTool") &&
            box->isVisibleTo(box->window()) && box->parentWidget() &&
            box->parentWidget()->objectName() == "PropertiesContainer") {
            current = box;
            return box;
        }
    }
    return nullptr;
}

static void updateControls(const QString &group, const QString &start, const QString &cancel,
                           const QString &status, int percent)
{
    auto box = compressionGroup(group);
    if (!box) return;
    auto form = qobject_cast<QFormLayout *>(box->layout());
    if (!form) return;
    for (auto button : box->findChildren<QPushButton *>()) {
        if (button->text() != start && button->text() != cancel) continue;
        auto bar = box->findChild<QProgressBar *>("EFCProgress");
        if (status.isEmpty()) {
            button->setText(start);
            button->setEnabled(true);
            if (bar) form->removeRow(bar);
            return;
        }
        if (!bar) {
            int row = -1;
            QFormLayout::ItemRole role;
            form->getWidgetPosition(button, &row, &role);
            if (row < 0) return;
            bar = new QProgressBar(box);
            bar->setObjectName("EFCProgress");
            bar->setAlignment(Qt::AlignCenter);
            form->insertRow(row, bar);
        }
        button->setText(cancel);
        button->setEnabled(percent != -3);
        bar->setRange(0, 100);
        bar->setFormat(status);
        if (percent >= 0) bar->setValue(percent);
        else if (percent == -2) bar->setValue(100);
        else if (percent == -1) bar->setValue(0);
        return;
    }
}

extern "C" __declspec(dllexport) void efc_progress(const char *group, const char *start, const char *cancel,
                                                  const char *status, int percent)
{
    if (!qApp) return;
    // Queued UI calls can outlive a Lua script reload.
    static HMODULE module = nullptr;
    if (!module && !GetModuleHandleExW(GET_MODULE_HANDLE_EX_FLAG_FROM_ADDRESS | GET_MODULE_HANDLE_EX_FLAG_PIN,
                                      reinterpret_cast<LPCWSTR>(&efc_progress), &module)) return;
    QMetaObject::invokeMethod(qApp, [title = QString::fromUtf8(group), run = QString::fromUtf8(start),
                                     stop = QString::fromUtf8(cancel), text = QString::fromUtf8(status), percent]() {
        if (percent == -4) {
            // The async encoder probe finished. Only reload the current EFC view.
            QWidget *view = compressionGroup(title);
            while (view && !view->inherits("OBSPropertiesView")) view = view->parentWidget();
            if (view && !view->findChild<QDialog *>())
                QMetaObject::invokeMethod(view, "ReloadProperties", Qt::QueuedConnection);
            return;
        }
        updateControls(title, run, stop, text, percent);
    }, Qt::QueuedConnection);
}
