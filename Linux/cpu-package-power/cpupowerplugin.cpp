#include "cpupowerplugin.h"

#include <systemstats/SensorContainer.h>
#include <systemstats/SensorObject.h>
#include <systemstats/SensorProperty.h>

#include <KPluginFactory>

#include <QDateTime>
#include <QFile>
#include <QFileInfo>

static const char kReadingPath[] = "/run/cpu-package-power/package_watts";
static const qint64 kStaleMs = 3000;

CpuPowerPlugin::CpuPowerPlugin(QObject *parent, const QVariantList &args)
    : SensorPlugin(parent, args)
{
    auto *container = new KSysGuard::SensorContainer(QStringLiteral("cpupower"), QStringLiteral("CPU Package Power"), this);
    auto *package = new KSysGuard::SensorObject(QStringLiteral("package"), QStringLiteral("Package"), container);
    m_packagePower = new KSysGuard::SensorProperty(QStringLiteral("power"), QStringLiteral("CPU Package Power"), 0.0, package);
    m_packagePower->setShortName(QStringLiteral("Package Power"));
    m_packagePower->setDescription(QStringLiteral("Whole-socket power from Intel RAPL, averaged over one second."));
    m_packagePower->setUnit(KSysGuard::UnitWatt);
    m_packagePower->setVariantType(QVariant::Double);
    m_packagePower->setMax(300);
}

CpuPowerPlugin::~CpuPowerPlugin() = default;

QString CpuPowerPlugin::providerName() const
{
    return QStringLiteral("cpupower");
}

void CpuPowerPlugin::update()
{
    const QFileInfo info(QString::fromLatin1(kReadingPath));
    if (!info.exists() || !info.isFile()) {
        m_packagePower->setValue(0.0);
        return;
    }
    const qint64 ageMs = info.lastModified().msecsTo(QDateTime::currentDateTime());
    if (ageMs > kStaleMs) {
        m_packagePower->setValue(0.0);
        return;
    }

    QFile file(info.filePath());
    if (!file.open(QIODevice::ReadOnly)) {
        return;
    }
    bool ok = false;
    const double watts = QString::fromUtf8(file.readAll()).trimmed().toDouble(&ok);
    if (!ok || watts < 0.0 || watts > 2000.0) {
        return;
    }
    m_packagePower->setValue(watts);
}

K_PLUGIN_CLASS_WITH_JSON(CpuPowerPlugin, "metadata.json")

#include "cpupowerplugin.moc"
