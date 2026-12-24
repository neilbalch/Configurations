#pragma once

#include <systemstats/SensorPlugin.h>

namespace KSysGuard
{
class SensorProperty;
}

class CpuPowerPlugin : public KSysGuard::SensorPlugin
{
    Q_OBJECT
public:
    CpuPowerPlugin(QObject *parent, const QVariantList &args);
    ~CpuPowerPlugin() override;

    QString providerName() const override;
    void update() override;

private:
    KSysGuard::SensorProperty *m_packagePower = nullptr;
};
