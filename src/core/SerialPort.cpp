#include "core/SerialPort.h"

#include <dirent.h>
#include <errno.h>
#include <fcntl.h>
#include <sys/ioctl.h>
#include <sys/select.h>
#include <termios.h>
#include <unistd.h>

#include <algorithm>
#include <cstring>

namespace qmx {

SerialPort::~SerialPort() { close(); }

static speed_t toSpeed(int baud) {
    switch (baud) {
        case 4800: return B4800;
        case 9600: return B9600;
        case 19200: return B19200;
        case 57600: return B57600;
        case 115200: return B115200;
        default: return B38400;
    }
}

bool SerialPort::open(const std::string& path, int baud, std::string& err) {
    close();
    int fd = ::open(path.c_str(), O_RDWR | O_NOCTTY | O_NONBLOCK);
    if (fd < 0) {
        err = "Cannot open " + path + ": " + std::strerror(errno);
        return false;
    }
    if (ioctl(fd, TIOCEXCL) == -1) {
        // Not fatal; just means another app could also open it.
    }
    termios tio{};
    if (tcgetattr(fd, &tio) != 0) {
        err = std::string("tcgetattr failed: ") + std::strerror(errno);
        ::close(fd);
        return false;
    }
    cfmakeraw(&tio);
    cfsetispeed(&tio, toSpeed(baud));
    cfsetospeed(&tio, toSpeed(baud));
    tio.c_cflag |= (CLOCAL | CREAD);
    tio.c_cflag &= ~(PARENB | CSTOPB | CSIZE | CRTSCTS);
    tio.c_cflag |= CS8;
    tio.c_cc[VMIN] = 0;
    tio.c_cc[VTIME] = 0;
    if (tcsetattr(fd, TCSANOW, &tio) != 0) {
        err = std::string("tcsetattr failed: ") + std::strerror(errno);
        ::close(fd);
        return false;
    }
    // Assert DTR, deassert RTS (RTS can key PTT on some setups).
    int bits = TIOCM_DTR;
    ioctl(fd, TIOCMBIS, &bits);
    bits = TIOCM_RTS;
    ioctl(fd, TIOCMBIC, &bits);
    tcflush(fd, TCIOFLUSH);
    fd_ = fd;
    path_ = path;
    return true;
}

void SerialPort::close() {
    if (fd_ >= 0) {
        ::close(fd_);
        fd_ = -1;
    }
}

bool SerialPort::write(const std::string& data) {
    if (fd_ < 0) return false;
    size_t off = 0;
    int spins = 0;
    while (off < data.size()) {
        ssize_t n = ::write(fd_, data.data() + off, data.size() - off);
        if (n > 0) {
            off += static_cast<size_t>(n);
        } else if (n < 0 && (errno == EAGAIN || errno == EINTR)) {
            if (++spins > 200) return false;
            usleep(1000);
        } else {
            return false;
        }
    }
    return true;
}

int SerialPort::read(char* buf, size_t max, int timeoutMs) {
    if (fd_ < 0) return -1;
    fd_set rf;
    FD_ZERO(&rf);
    FD_SET(fd_, &rf);
    timeval tv{timeoutMs / 1000, (timeoutMs % 1000) * 1000};
    int r = select(fd_ + 1, &rf, nullptr, nullptr, &tv);
    if (r < 0) return errno == EINTR ? 0 : -1;
    if (r == 0) return 0;
    ssize_t n = ::read(fd_, buf, max);
    if (n < 0) return (errno == EAGAIN || errno == EINTR) ? 0 : -1;
    if (n == 0) return -1;  // readable but EOF: device unplugged
    return static_cast<int>(n);
}

std::vector<std::string> SerialPort::listPorts() {
    std::vector<std::string> ports;
    if (DIR* d = opendir("/dev")) {
        while (dirent* e = readdir(d)) {
            std::string n = e->d_name;
            if (n.rfind("cu.", 0) == 0) ports.push_back("/dev/" + n);
        }
        closedir(d);
    }
    auto rank = [](const std::string& p) {
        if (p.find("usbmodem") != std::string::npos) return 0;
        if (p.find("usbserial") != std::string::npos) return 1;
        return 2;
    };
    std::sort(ports.begin(), ports.end(), [&](const std::string& a, const std::string& b) {
        int ra = rank(a), rb = rank(b);
        return ra != rb ? ra < rb : a < b;
    });
    return ports;
}

}  // namespace qmx
