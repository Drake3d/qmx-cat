// Byte transport used by RadioController: a real serial port or the simulator.
#pragma once

#include <cstddef>
#include <string>

namespace qmx {

class Transport {
public:
    virtual ~Transport() = default;
    virtual bool write(const std::string& data) = 0;
    // Reads up to max bytes, waiting at most timeoutMs. Returns bytes read,
    // 0 on timeout, -1 if the device went away.
    virtual int read(char* buf, size_t max, int timeoutMs) = 0;
    virtual std::string description() const = 0;
};

}  // namespace qmx
