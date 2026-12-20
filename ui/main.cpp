#include <QAbstractItemView>
#include <QAction>
#include <QApplication>
#include <QCloseEvent>
#include <QColor>
#include <QFont>
#include <QHBoxLayout>
#include <QHideEvent>
#include <QIcon>
#include <QJsonArray>
#include <QJsonDocument>
#include <QJsonObject>
#include <QJsonParseError>
#include <QJsonValue>
#include <QLabel>
#include <QLineEdit>
#include <QListWidget>
#include <QListWidgetItem>
#include <QMenu>
#include <QPainter>
#include <QPixmap>
#include <QPointer>
#include <QProcess>
#include <QPushButton>
#include <QShowEvent>
#include <QSlider>
#include <QStandardPaths>
#include <QString>
#include <QStringList>
#include <QSystemTrayIcon>
#include <QTimer>
#include <QVBoxLayout>
#include <QVector>
#include <QWidget>
#include <functional>
#include <memory>

struct pack
{
    QString name;
    QString title;
    QString author;
    int clips = 0;
    bool custom = false;
    bool active = false;
};

static QString clean_error(const QString &error, const QString &fallback)
{
    const QString text = error.trimmed();
    if (text.isEmpty())
        return fallback;
    const int cut = text.indexOf(QLatin1Char('\n'));
    return cut < 0 ? text : text.left(cut).trimmed();
}

static QString pack_label(const pack &entry)
{
    QString text = entry.title.isEmpty() ? entry.name : entry.title;
    if (!entry.author.isEmpty())
        text += QStringLiteral(" · ") + entry.author;
    if (entry.clips > 0)
        text += QStringLiteral(" · ") + QString::number(entry.clips);
    if (entry.custom)
        text += QStringLiteral(" · custom");
    return text;
}

static QString pack_tip(const pack &entry)
{
    QStringList lines;
    lines << entry.name;
    if (!entry.title.isEmpty() && entry.title != entry.name)
        lines << entry.title;
    if (!entry.author.isEmpty())
        lines << entry.author;
    lines << QStringLiteral("%1 clips").arg(entry.clips);
    if (entry.custom)
        lines << QStringLiteral("custom");
    return lines.join(QLatin1Char('\n'));
}

static QIcon make_icon()
{
    QPixmap pixmap(64, 64);
    pixmap.fill(Qt::transparent);
    QPainter painter(&pixmap);
    painter.setRenderHint(QPainter::Antialiasing, true);
    painter.setPen(Qt::NoPen);
    painter.setBrush(QColor(0x6d, 0x5d, 0xfc));
    painter.drawRoundedRect(QRectF(2, 2, 60, 60), 15, 15);
    painter.setBrush(QColor(255, 255, 255, 235));
    painter.drawRoundedRect(QRectF(13, 17, 38, 9), 4.5, 4.5);
    painter.setBrush(QColor(255, 255, 255, 190));
    painter.drawRoundedRect(QRectF(13, 31, 27, 9), 4.5, 4.5);
    painter.setBrush(QColor(255, 255, 255, 130));
    painter.drawRoundedRect(QRectF(13, 45, 32, 6), 3, 3);
    painter.end();
    return QIcon(pixmap);
}

class cli
{
public:
    using done = std::function<void(int, const QString &, const QString &)>;

    cli()
    {
        const auto name = QStringLiteral("yap");
        program = QStandardPaths::findExecutable(name, {QCoreApplication::applicationDirPath()});
        if (program.isEmpty())
            program = QStandardPaths::findExecutable(name);
    }

    bool found() const
    {
        return !program.isEmpty();
    }

    QProcess *run(const QStringList &arguments, QObject *owner, done callback) const
    {
        if (program.isEmpty()) {
            QTimer::singleShot(0, owner, [callback]() {
                if (callback)
                    callback(-1, QString(), QStringLiteral("yap: not found in PATH"));
            });
            return nullptr;
        }
        auto *process = new QProcess(owner);
        auto handled = std::make_shared<bool>(false);
        auto finish = [process, callback, handled](int code, const QString &output, const QString &error) {
            if (*handled)
                return;
            *handled = true;
            process->deleteLater();
            if (callback)
                callback(code, output, error);
        };
        QObject::connect(process, &QProcess::errorOccurred, owner, [finish](QProcess::ProcessError failure) {
            if (failure == QProcess::FailedToStart)
                finish(-1, QString(), QStringLiteral("yap: not found in PATH"));
        });
        QObject::connect(process, qOverload<int, QProcess::ExitStatus>(&QProcess::finished), owner,
                         [process, finish](int code, QProcess::ExitStatus status) {
                             const QString output = QString::fromUtf8(process->readAllStandardOutput());
                             const QString error = QString::fromUtf8(process->readAllStandardError());
                             finish(status == QProcess::NormalExit ? code : -1, output, error);
                         });
        process->start(program, arguments);
        return process;
    }

private:
    QString program;
};

class window : public QWidget
{
public:
    explicit window(QWidget *parent = nullptr);

    void start();

protected:
    void closeEvent(QCloseEvent *event) override;
    void showEvent(QShowEvent *event) override;
    void hideEvent(QHideEvent *event) override;

private:
    void build_tray();
    void load_packs();
    void load_status();
    void fill_list();
    void filter_list(const QString &text);
    bool select_pack(const QString &name);
    void update_active_item();
    void set_active(const QString &name);
    void stop_preview();
    void preview_pack();
    void use_pack();
    void activate_pack(const QString &name);
    void commit_volume();
    void push_volume(int value, const QString &note);
    void apply_volume(int value);
    void set_muted(bool mute_now);
    void update_mute_actions();
    void set_status(const QString &text);
    void toggle_window();
    void update_toggle_text();
    const pack *selected() const;

    cli tool;
    QVector<pack> packs;
    QString active_name;
    QString requested;
    QLabel *active_label = nullptr;
    QLabel *status_label = nullptr;
    QLabel *volume_label = nullptr;
    QLineEdit *search_box = nullptr;
    QListWidget *pack_list = nullptr;
    QPushButton *preview_button = nullptr;
    QPushButton *use_button = nullptr;
    QSlider *volume_slider = nullptr;
    QTimer *preview_timer = nullptr;
    QTimer *volume_timer = nullptr;
    QSystemTrayIcon *tray = nullptr;
    QMenu *tray_menu = nullptr;
    QAction *tray_pack = nullptr;
    QAction *tray_toggle = nullptr;
    QAction *tray_mute = nullptr;
    QAction *tray_unmute = nullptr;
    QPointer<QProcess> preview_process;
    quint64 preview_token = 0;
    int volume_value = 100;
    int saved_volume = 100;
    int restore_value = 70;
    bool muted = false;
    bool quiet_selection = false;
    bool quiet_volume = false;
    bool writing = false;
    bool switching = false;
    bool started = false;
};

window::window(QWidget *parent) : QWidget(parent)
{
    setWindowTitle(QStringLiteral("yap"));
    setWindowIcon(make_icon());
    setMinimumSize(420, 460);
    resize(520, 640);

    auto *column = new QVBoxLayout(this);
    column->setContentsMargins(16, 16, 16, 16);
    column->setSpacing(8);

    active_label = new QLabel(QStringLiteral("current pack: none"), this);
    QFont active_font = active_label->font();
    active_font.setBold(true);
    active_font.setPointSize(active_font.pointSize() + 2);
    active_label->setFont(active_font);
    column->addWidget(active_label);

    search_box = new QLineEdit(this);
    search_box->setPlaceholderText(QStringLiteral("search packs"));
    search_box->setClearButtonEnabled(true);
    column->addWidget(search_box);

    pack_list = new QListWidget(this);
    pack_list->setSelectionMode(QAbstractItemView::SingleSelection);
    pack_list->setUniformItemSizes(true);
    column->addWidget(pack_list, 1);

    auto *actions = new QHBoxLayout();
    preview_button = new QPushButton(QStringLiteral("preview"), this);
    use_button = new QPushButton(QStringLiteral("use"), this);
    auto *updates = new QPushButton(QStringLiteral("check for updates"), this);
    connect(updates, &QPushButton::clicked, this, [this, updates]() {
        updates->setEnabled(false);
        tool.run({QStringLiteral("update"), QStringLiteral("--check")}, this,
                 [this, updates](int code, const QString &output, const QString &error) {
                     updates->setEnabled(true);
                     set_status((code ? error : output).trimmed());
                 });
    });
    actions->addWidget(updates);
    actions->addWidget(preview_button);
    actions->addWidget(use_button);
    column->addLayout(actions);

    auto *volume_row = new QHBoxLayout();
    auto *volume_title = new QLabel(QStringLiteral("volume"), this);
    volume_slider = new QSlider(Qt::Horizontal, this);
    volume_slider->setRange(0, 100);
    volume_slider->setSingleStep(1);
    volume_slider->setPageStep(5);
    volume_slider->setValue(volume_value);
    volume_label = new QLabel(QStringLiteral("--"), this);
    volume_label->setMinimumWidth(40);
    volume_label->setAlignment(Qt::AlignRight | Qt::AlignVCenter);
    volume_row->addWidget(volume_title);
    volume_row->addWidget(volume_slider, 1);
    volume_row->addWidget(volume_label);
    column->addLayout(volume_row);

    status_label = new QLabel(QStringLiteral("starting"), this);
    status_label->setWordWrap(true);
    status_label->setTextFormat(Qt::PlainText);
    column->addWidget(status_label);

    preview_button->setEnabled(false);
    use_button->setEnabled(false);
    volume_slider->setEnabled(false);

    preview_timer = new QTimer(this);
    preview_timer->setSingleShot(true);
    preview_timer->setInterval(250);

    volume_timer = new QTimer(this);
    volume_timer->setSingleShot(true);
    volume_timer->setInterval(200);

    connect(preview_timer, &QTimer::timeout, this, [this]() {
        preview_pack();
    });
    connect(volume_timer, &QTimer::timeout, this, [this]() {
        commit_volume();
    });
    connect(search_box, &QLineEdit::textChanged, this, [this](const QString &text) {
        filter_list(text);
    });
    connect(pack_list, &QListWidget::currentItemChanged, this,
            [this](QListWidgetItem *current, QListWidgetItem *) {
                stop_preview();
                const bool usable = current != nullptr && tool.found();
                preview_button->setEnabled(usable);
                use_button->setEnabled(usable);
                if (usable && !quiet_selection)
                    preview_timer->start();
            });
    connect(pack_list, &QListWidget::itemDoubleClicked, this, [this](QListWidgetItem *) {
        use_pack();
    });
    connect(preview_button, &QPushButton::clicked, this, [this]() {
        preview_pack();
    });
    connect(use_button, &QPushButton::clicked, this, [this]() {
        use_pack();
    });
    connect(volume_slider, &QSlider::valueChanged, this, [this](int value) {
        volume_label->setText(QString::number(value));
        if (quiet_volume)
            return;
        volume_value = value;
        muted = value == 0;
        if (value > 0)
            restore_value = value;
        update_mute_actions();
        volume_timer->start();
    });

    build_tray();
}

void window::start()
{
    if (!tool.found()) {
        set_status(QStringLiteral("yap not found in PATH"));
        return;
    }
    started = true;
    search_box->setFocus();
    load_packs();
    load_status();
}

void window::build_tray()
{
    tray_menu = new QMenu(this);
    tray_pack = tray_menu->addAction(QStringLiteral("no pack"));
    tray_pack->setEnabled(false);
    tray_menu->addSeparator();
    tray_toggle = tray_menu->addAction(QStringLiteral("hide window"));
    tray_mute = tray_menu->addAction(QStringLiteral("mute"));
    tray_unmute = tray_menu->addAction(QStringLiteral("unmute"));
    tray_menu->addSeparator();
    QAction *quit_action = tray_menu->addAction(QStringLiteral("quit"));

    connect(tray_toggle, &QAction::triggered, this, [this]() {
        toggle_window();
    });
    connect(tray_mute, &QAction::triggered, this, [this]() {
        set_muted(true);
    });
    connect(tray_unmute, &QAction::triggered, this, [this]() {
        set_muted(false);
    });
    connect(quit_action, &QAction::triggered, qApp, &QApplication::quit);

    tray = new QSystemTrayIcon(make_icon(), this);
    tray->setToolTip(QStringLiteral("yap"));
    tray->setContextMenu(tray_menu);
    connect(tray, &QSystemTrayIcon::activated, this, [this](QSystemTrayIcon::ActivationReason reason) {
        if (reason == QSystemTrayIcon::Trigger || reason == QSystemTrayIcon::DoubleClick)
            toggle_window();
    });
    tray->show();
    update_mute_actions();
}

void window::load_packs()
{
    set_status(QStringLiteral("loading packs"));
    tool.run({QStringLiteral("--json"), QStringLiteral("packs")}, this,
             [this](int code, const QString &output, const QString &error) {
                 if (code != 0) {
                     set_status(clean_error(error, QStringLiteral("could not read packs")));
                     return;
                 }
                 QJsonParseError problem{};
                 const QJsonDocument document = QJsonDocument::fromJson(output.toUtf8(), &problem);
                 if (problem.error != QJsonParseError::NoError || !document.isArray()) {
                     set_status(QStringLiteral("yap printed bad json"));
                     return;
                 }
                 QVector<pack> loaded;
                 const QJsonArray entries = document.array();
                 for (const QJsonValue &value : entries) {
                     if (!value.isObject())
                         continue;
                     const QJsonObject object = value.toObject();
                     const QString name = object.value(QStringLiteral("name")).toString();
                     if (name.isEmpty() || object.value(QStringLiteral("clips")).toInt() == 0)
                         continue;
                     pack entry;
                     entry.name = name;
                     entry.title = object.value(QStringLiteral("title")).toString(name);
                     entry.author = object.value(QStringLiteral("author")).toString();
                     entry.clips = object.value(QStringLiteral("clips")).toInt();
                     entry.custom = object.value(QStringLiteral("local")).toBool(object.value(QStringLiteral("custom")).toBool());
                     entry.active = object.value(QStringLiteral("current")).toBool(object.value(QStringLiteral("active")).toBool());
                     loaded.append(entry);
                 }
                 packs = loaded;
                 fill_list();
                 if (packs.isEmpty()) {
                     set_status(QStringLiteral("no packs found"));
                     return;
                 }
                 set_status(QStringLiteral("%1 packs").arg(packs.size()));
             });
}

void window::load_status()
{
    const int before = writing || volume_timer->isActive() ? -1 : volume_value;
    const QString pack = requested;
    tool.run({QStringLiteral("--json"), QStringLiteral("status")}, this,
             [this, before, pack](int code, const QString &output, const QString &error) {
        const auto status = QJsonDocument::fromJson(output.toUtf8()).object();
        const int level = status.value(QStringLiteral("volume")).toInt(-1);
        volume_slider->setEnabled(true);
        if (code != 0 || level < 0 || level > 100) {
            set_status(clean_error(error, QStringLiteral("could not read yap status")));
            update_mute_actions();
            return;
        }
        if (!switching && requested == pack)
            set_active(status.value(QStringLiteral("mode")).toString());
        if (!writing && !volume_timer->isActive() && volume_value == before) {
            saved_volume = level;
            apply_volume(level);
        }
    });
}

void window::fill_list()
{
    QString active;
    for (const pack &entry : packs) {
        if (entry.active) {
            active = entry.name;
            break;
        }
    }
    if (active.isEmpty())
        active = active_name;

    quiet_selection = true;
    pack_list->clear();
    for (const pack &entry : packs) {
        auto *item = new QListWidgetItem(pack_label(entry), pack_list);
        item->setData(Qt::UserRole, entry.name);
        item->setData(Qt::UserRole + 1,
                      entry.name + QLatin1Char(' ') + entry.title + QLatin1Char(' ') + entry.author);
        item->setToolTip(pack_tip(entry));
    }
    if (!active.isEmpty())
        select_pack(active);
    set_active(active);
    quiet_selection = false;
    filter_list(search_box->text());
}

void window::filter_list(const QString &text)
{
    const QString needle = text.trimmed();
    QListWidgetItem *first = nullptr;
    quiet_selection = true;
    for (int index = 0; index < pack_list->count(); ++index) {
        QListWidgetItem *item = pack_list->item(index);
        const bool match = needle.isEmpty() || item->text().contains(needle, Qt::CaseInsensitive)
                           || item->data(Qt::UserRole + 1).toString().contains(needle, Qt::CaseInsensitive);
        item->setHidden(!match);
        if (match && !first)
            first = item;
    }
    quiet_selection = false;

    if (!first) {
        quiet_selection = true;
        pack_list->setCurrentItem(nullptr);
        quiet_selection = false;
    } else if (!pack_list->currentItem() || pack_list->currentItem()->isHidden()) {
        quiet_selection = true;
        pack_list->setCurrentItem(first);
        quiet_selection = false;
    }

    const QListWidgetItem *current = pack_list->currentItem();
    const bool usable = current != nullptr && !current->isHidden() && tool.found();
    preview_button->setEnabled(usable);
    use_button->setEnabled(usable);
}

bool window::select_pack(const QString &name)
{
    for (int index = 0; index < pack_list->count(); ++index) {
        QListWidgetItem *item = pack_list->item(index);
        if (item->data(Qt::UserRole).toString() == name) {
            pack_list->setCurrentItem(item);
            pack_list->scrollToItem(item);
            return true;
        }
    }
    return false;
}

void window::update_active_item()
{
    for (int index = 0; index < pack_list->count(); ++index) {
        QListWidgetItem *item = pack_list->item(index);
        QFont font = item->font();
        font.setBold(!active_name.isEmpty() && item->data(Qt::UserRole).toString() == active_name);
        item->setFont(font);
    }
}

void window::set_active(const QString &name)
{
    active_name = name;
    active_label->setText(name.isEmpty() ? QStringLiteral("current pack: none")
                                         : QStringLiteral("current pack: ") + name);
    if (tray_pack)
        tray_pack->setText(name.isEmpty() ? QStringLiteral("no pack") : name);
    if (tray)
        tray->setToolTip(name.isEmpty() ? QStringLiteral("yap") : QStringLiteral("yap: ") + name);
    update_active_item();
}

const pack *window::selected() const
{
    const QListWidgetItem *item = pack_list->currentItem();
    if (!item || item->isHidden())
        return nullptr;
    const QString name = item->data(Qt::UserRole).toString();
    for (const pack &entry : packs) {
        if (entry.name == name)
            return &entry;
    }
    return nullptr;
}

void window::stop_preview()
{
    preview_timer->stop();
    ++preview_token;
    if (preview_process && preview_process->state() != QProcess::NotRunning) {
        preview_process->kill();
        if (status_label->text().startsWith(QStringLiteral("preview ")))
            set_status(QString());
    }
    preview_process = nullptr;
}

void window::preview_pack()
{
    const pack *entry = selected();
    if (!entry || !tool.found() || !isVisible())
        return;
    stop_preview();
    const quint64 token = preview_token;
    const QString name = entry->name;
    set_status(QStringLiteral("preview ") + name);
    preview_process = tool.run({QStringLiteral("preview"), name}, this,
                               [this, token, name](int code, const QString &, const QString &error) {
                                   if (token != preview_token)
                                       return;
                                   preview_process = nullptr;
                                   set_status(code == 0
                                                  ? QStringLiteral("previewed ") + name
                                                  : clean_error(error, QStringLiteral("could not preview ") + name));
                               });
}

void window::use_pack()
{
    const pack *entry = selected();
    if (!entry || !tool.found())
        return;
    stop_preview();
    requested = entry->name;
    if (!switching)
        activate_pack(requested);
}

void window::activate_pack(const QString &name)
{
    switching = true;
    use_button->setEnabled(false);
    set_status(QStringLiteral("switching to ") + name);
    tool.run({name}, this, [this, name](int code, const QString &, const QString &error) {
        if (code == 0)
            set_active(name);
        if (requested != name) {
            activate_pack(requested);
            return;
        }
        switching = false;
        const QListWidgetItem *current = pack_list->currentItem();
        use_button->setEnabled(current != nullptr && !current->isHidden() && tool.found());
        if (code != 0) {
            set_status(clean_error(error, QStringLiteral("could not select ") + name));
            return;
        }
        set_status(QStringLiteral("using ") + name);
    });
}

void window::commit_volume()
{
    push_volume(volume_value, muted ? QStringLiteral("muted")
                                    : QStringLiteral("volume ") + QString::number(volume_value));
}

void window::push_volume(int value, const QString &note)
{
    if (!tool.found() || writing)
        return;
    writing = true;
    const int wanted = qBound(0, value, 100);
    tool.run({QStringLiteral("volume"), QString::number(wanted)}, this,
             [this, wanted, note](int code, const QString &, const QString &error) {
                 writing = false;
                 if (code == 0)
                     saved_volume = wanted;
                 if (wanted != volume_value) {
                     if (!volume_timer->isActive())
                         commit_volume();
                     return;
                 }
                 if (code != 0) {
                     apply_volume(saved_volume);
                     set_status(clean_error(error, QStringLiteral("could not set volume")));
                     return;
                 }
                 set_status(note.isEmpty() ? QStringLiteral("volume ") + QString::number(wanted) : note);
             });
}

void window::apply_volume(int value)
{
    const int level = qBound(0, value, 100);
    volume_value = level;
    quiet_volume = true;
    volume_slider->setValue(level);
    volume_label->setText(QString::number(level));
    quiet_volume = false;
    muted = level == 0;
    if (!muted)
        restore_value = level;
    update_mute_actions();
}

void window::set_muted(bool mute_now)
{
    if (!tool.found())
        return;
    volume_timer->stop();
    if (mute_now) {
        if (!muted && volume_value > 0)
            restore_value = volume_value;
        apply_volume(0);
        push_volume(0, QStringLiteral("muted"));
    } else {
        const int level = restore_value > 0 ? restore_value : 70;
        apply_volume(level);
        push_volume(level, QStringLiteral("unmuted"));
    }
}

void window::update_mute_actions()
{
    if (!tray_mute || !tray_unmute)
        return;
    tray_mute->setEnabled(volume_slider->isEnabled() && !muted);
    tray_unmute->setEnabled(volume_slider->isEnabled() && muted);
}

void window::set_status(const QString &text)
{
    status_label->setText(text);
    status_label->setToolTip(text);
}

void window::toggle_window()
{
    if (isVisible()) {
        hide();
        return;
    }
    show();
    raise();
    activateWindow();
}

void window::update_toggle_text()
{
    if (tray_toggle)
        tray_toggle->setText(isVisible() ? QStringLiteral("hide window") : QStringLiteral("show window"));
}

void window::showEvent(QShowEvent *event)
{
    QWidget::showEvent(event);
    if (started)
        load_status();
    update_toggle_text();
}

void window::hideEvent(QHideEvent *event)
{
    stop_preview();
    QWidget::hideEvent(event);
    update_toggle_text();
}

void window::closeEvent(QCloseEvent *event)
{
    if (QSystemTrayIcon::isSystemTrayAvailable() && tray && tray->isVisible()) {
        event->ignore();
        hide();
        return;
    }
    QWidget::closeEvent(event);
    QApplication::quit();
}

int main(int argc, char *argv[])
{
    QApplication app(argc, argv);
    QApplication::setApplicationName(QStringLiteral("yap-ui"));
    QApplication::setApplicationDisplayName(QStringLiteral("yap"));
    QApplication::setDesktopFileName(QStringLiteral("yap"));
    if (argc == 3 && QString::fromLocal8Bit(argv[1]) == QStringLiteral("--export-icon"))
        return make_icon().pixmap(64, 64).save(QString::fromLocal8Bit(argv[2])) ? 0 : 1;
    QApplication::setWindowIcon(make_icon());
    QApplication::setQuitOnLastWindowClosed(false);

    window gui;
    gui.show();
    gui.start();
    return app.exec();
}
