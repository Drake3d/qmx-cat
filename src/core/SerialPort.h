#pragma once

#include <string>
#include <vector>

#include "core/Transport.h"

namespace qmx {

class SerialPort : public Transport {
public:
    ~SerialPort() override;
    bool open(const std::string& path, int baud, std::string& err);
    void close();
    bool isOpen() const { return fd_ >= 0; }

    bool write(const std::string& data) override;
    int read(char* buf, size_t max, int timeoutMs) override;
    std::string description() const override { return path_; }

    // /dev/cu.* devices, USB modems (the QMX) first.
    static std::vector<std::string> listPorts();

private:
    int fd_ = -1;
    std::string path_;
};

}  // namespace qmx
