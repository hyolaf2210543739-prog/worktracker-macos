#import <Foundation/Foundation.h>
#include <CommonCrypto/CommonDigest.h>
#include <fcntl.h>
#include <sys/file.h>
#include <sys/stat.h>
#include <unistd.h>

#include <cstdio>
#include <iostream>
#include <memory>
#include <optional>
#include <stdexcept>
#include <string>
#include <vector>

#include "core_adi.h"
#include "error.h"

namespace {
constexpr int64_t anonymousAccount = -2;
constexpr size_t maximumMessage = 128 * 1024;
constexpr NSUInteger maximumStateSize = 1024 * 1024;
constexpr NSUInteger appleImageLength = 1676560;
constexpr uint64_t appleDispatchOffset = 0x979a0;

class RequestError : public std::runtime_error {
public:
    RequestError(const char *code, const char *message) : std::runtime_error(message), code(code) {}
    const char *code;
};

class FileDescriptor {
public:
    explicit FileDescriptor(int value = -1) : value_(value) {}
    ~FileDescriptor() { if (value_ >= 0) close(value_); }
    FileDescriptor(const FileDescriptor &) = delete;
    FileDescriptor &operator=(const FileDescriptor &) = delete;

    int value() const { return value_; }
    int release() { const int value = value_; value_ = -1; return value; }

private:
    int value_;
};

NSString *requiredString(NSDictionary *request, NSString *key) {
    id value = request[key];
    if (![value isKindOfClass:[NSString class]] || [value length] == 0) {
        throw RequestError("invalid_request", "A required text field is missing.");
    }
    return value;
}

std::vector<uint8_t> bytes(NSData *data) {
    if (data.length == 0) return {};
    const auto *first = static_cast<const uint8_t *>(data.bytes);
    return {first, first + data.length};
}

NSData *dataFrom(const std::vector<uint8_t> &value) {
    return [NSData dataWithBytes:value.data() length:value.size()];
}

std::vector<uint8_t> requiredBase64(NSDictionary *request, NSString *key) {
    NSData *data = [[NSData alloc] initWithBase64EncodedString:requiredString(request, key) options:0];
    if (data.length == 0 || data.length > maximumMessage) {
        throw RequestError("invalid_request", "A required binary field is not valid Base64.");
    }
    return bytes(data);
}

NSString *base64(const std::vector<uint8_t> &value) {
    return [dataFrom(value) base64EncodedStringWithOptions:0];
}

uint64_t requiredRouting(NSDictionary *request) {
    id value = request[@"routing"];
    if (![value isKindOfClass:[NSNumber class]]
        || CFGetTypeID((__bridge CFTypeRef)value) == CFBooleanGetTypeID()
        || CFNumberIsFloatType((__bridge CFNumberRef)value)
        || [value compare:@0] != NSOrderedDescending) {
        throw RequestError("invalid_request", "A positive routing number is required.");
    }
    return [value unsignedLongLongValue];
}

std::vector<uint8_t> uuidBytes(NSString *value) {
    const char *text = value.UTF8String;
    const std::string uuid = text ? text : "";
    if (uuid.size() != 32 || uuid.find_first_not_of("0123456789abcdefABCDEF") != std::string::npos) {
        throw RequestError("invalid_request", "The host UUID must contain 32 hexadecimal digits.");
    }

    std::vector<uint8_t> result;
    for (size_t i = 0; i < uuid.size(); i += 2) {
        result.push_back(static_cast<uint8_t>(std::stoul(uuid.substr(i, 2), nullptr, 16)));
    }
    return result;
}

NSData *verifiedAppleImage(NSString *path) {
    NSDictionary *attributes = [[NSFileManager defaultManager] attributesOfItemAtPath:path error:nil];
    if ([attributes fileSize] != appleImageLength) {
        throw RequestError("io_error", "The official CoreADI library could not be read.");
    }
    NSData *image = [NSData dataWithContentsOfFile:path options:NSDataReadingMappedIfSafe error:nil];
    if (image.length != appleImageLength) {
        throw RequestError("io_error", "The official CoreADI library could not be read.");
    }

    unsigned char digest[CC_SHA256_DIGEST_LENGTH];
    CC_SHA256(image.bytes, static_cast<CC_LONG>(image.length), digest);
    constexpr char hex[] = "0123456789abcdef";
    std::string hash;
    for (auto value : digest) {
        hash.push_back(hex[value >> 4]);
        hash.push_back(hex[value & 0xf]);
    }
    if (hash != "2eafc3c79c7f41a8afbfbeaaf23ee5dab5ad5bda55ec8e54dbc0ddf1d20ce630") {
        throw RequestError("invalid_request", "The CoreADI library checksum does not match Apple's pinned build.");
    }
    return image;
}

void makePrivateDirectory(NSString *path) {
    BOOL created = [[NSFileManager defaultManager] createDirectoryAtPath:path
                                           withIntermediateDirectories:YES
                                                            attributes:@{NSFilePosixPermissions: @0700}
                                                                 error:nil];
    struct stat details {};
    if (!created || lstat(path.fileSystemRepresentation, &details) != 0 || !S_ISDIR(details.st_mode)
        || details.st_uid != geteuid() || (details.st_mode & 077) != 0) {
        throw RequestError("io_error", "The ADI state directory is unavailable or not private.");
    }
}

bool validStateName(NSString *name) {
    return name.length > 0 && ![name isEqualToString:@"."] && ![name isEqualToString:@".."]
        && [name isEqualToString:name.lastPathComponent];
}

void restoreState(macadi::CoreAdi &core, NSString *path) {
    struct stat details {};
    if (lstat(path.fileSystemRepresentation, &details) != 0) {
        if (errno == ENOENT) return;
        throw RequestError("io_error", "The ADI state could not be opened.");
    }
    if (!S_ISREG(details.st_mode) || details.st_uid != geteuid() || (details.st_mode & 077) != 0
        || details.st_size < 0 || static_cast<uint64_t>(details.st_size) > maximumStateSize) {
        throw RequestError("io_error", "The ADI state file is invalid.");
    }

    NSData *snapshot = [NSData dataWithContentsOfFile:path options:0 error:nil];
    if (!snapshot) throw RequestError("io_error", "The ADI state could not be read.");
    id objects = [NSPropertyListSerialization propertyListWithData:snapshot
                                                           options:NSPropertyListImmutable
                                                            format:nil
                                                             error:nil];
    if (![objects isKindOfClass:[NSDictionary class]]) {
        throw RequestError("io_error", "The ADI state could not be decoded.");
    }

    NSDictionary *files = objects;
    for (id name in files) {
        id contents = files[name];
        if (![name isKindOfClass:[NSString class]] || !validStateName(name)
            || ![contents isKindOfClass:[NSData class]]) {
            throw RequestError("io_error", "The ADI state contains an invalid record.");
        }
        core.storePut([name UTF8String], bytes(contents));
    }
}

class Service {
public:
    ~Service() { if (lock_ >= 0) close(lock_); }

    NSDictionary *request(NSDictionary *input) {
        NSString *operation = requiredString(input, @"op");
        if ([operation isEqualToString:@"initialize"]) {
            initialize(input);
            return @{@"ok": @YES};
        }

        if (!core_ || failed_) {
            throw RequestError("invalid_state", "The ADI helper is not available.");
        }
        if ([operation isEqualToString:@"finish"]) {
            finish(input);
            return @{@"ok": @YES};
        }
        if (pending_) {
            throw RequestError("invalid_state", "Finish the pending provisioning session first.");
        }
        if ([operation isEqualToString:@"status"]) {
            return @{@"ok": @YES, @"provisioned": @(core_->provisioned(anonymousAccount))};
        }
        if ([operation isEqualToString:@"start"]) {
            return start(input);
        }
        if ([operation isEqualToString:@"otp"]) {
            const auto headers = core_->headers(anonymousAccount);
            persist();
            return @{@"ok": @YES, @"mid": base64(headers.mid), @"otp": base64(headers.otp),
                     @"routing": @(headers.routing)};
        }
        if ([operation isEqualToString:@"synchronize"]) {
            auto [mid, srm] = core_->sync(anonymousAccount, requiredBase64(input, @"sim"));
            persist();
            return @{@"ok": @YES, @"mid": base64(mid), @"srm": base64(srm)};
        }
        throw RequestError("invalid_request", "Unknown ADI operation.");
    }

private:
    void initialize(NSDictionary *input) {
        if (core_) throw RequestError("invalid_state", "The ADI helper is already initialized.");
        NSString *libraryPath = requiredString(input, @"libraryPath");
        NSString *storePath = requiredString(input, @"storePath");
        if (!libraryPath.isAbsolutePath || !storePath.isAbsolutePath) {
            throw RequestError("invalid_request", "The library and state paths must be absolute.");
        }

        auto uuid = uuidBytes(requiredString(input, @"hostUUID"));
        NSData *image = verifiedAppleImage(libraryPath);
        makePrivateDirectory(storePath);
        NSString *lockPath = [storePath stringByAppendingPathComponent:@"state.lock"];
        FileDescriptor lock(open(lockPath.fileSystemRepresentation, O_RDWR | O_CREAT | O_CLOEXEC | O_NOFOLLOW, 0600));
        struct stat details {};
        if (lock.value() < 0 || fstat(lock.value(), &details) != 0 || !S_ISREG(details.st_mode)
            || details.st_uid != geteuid() || (details.st_mode & 077) != 0
            || flock(lock.value(), LOCK_EX | LOCK_NB) != 0) {
            throw RequestError("io_error", "The ADI state is unavailable or already in use.");
        }

        auto core = std::make_unique<macadi::CoreAdi>(bytes(image), appleDispatchOffset);
        core->setHostUuid(uuid.data());
        NSString *snapshot = [storePath stringByAppendingPathComponent:@"state.plist"];
        restoreState(*core, snapshot);
        statePath_ = snapshot;
        lock_ = lock.release();
        core_ = std::move(core);
    }

    NSDictionary *start(NSDictionary *input) {
        const auto spim = requiredBase64(input, @"spim");
        if (core_->provisioned(anonymousAccount)) {
            throw RequestError("invalid_state", "This ADI identity is already provisioned.");
        }
        auto [cpim, session] = core_->provisioningBegin(anonymousAccount, spim);
        pending_ = session;
        return @{@"ok": @YES, @"cpim": base64(cpim)};
    }

    void finish(NSDictionary *input) {
        if (!pending_) throw RequestError("invalid_state", "There is no pending provisioning session.");
        const auto ptm = requiredBase64(input, @"ptm");
        const auto tk = requiredBase64(input, @"tk");
        const auto routing = requiredRouting(input);
        const auto session = *pending_;
        pending_.reset();
        core_->provisioningFinish(anonymousAccount, session, ptm, tk, routing);
        persist();
    }

    void persist() {
        NSMutableDictionary<NSString *, NSData *> *files = [NSMutableDictionary dictionary];
        for (const auto &[name, value] : core_->storeFiles()) {
            if (name == "adi.pb") continue;
            NSString *record = [NSString stringWithUTF8String:name.c_str()];
            if (!validStateName(record)) {
                failed_ = true;
                throw RequestError("io_error", "The emulator produced an invalid state record.");
            }
            files[record] = dataFrom(value);
        }

        NSData *snapshot = [NSPropertyListSerialization dataWithPropertyList:files
                                                                       format:NSPropertyListBinaryFormat_v1_0
                                                                      options:0
                                                                        error:nil];
        if (!snapshot || snapshot.length > maximumStateSize
            || ![snapshot writeToFile:statePath_ options:NSDataWritingAtomic error:nil]) {
            failed_ = true;
            throw RequestError("io_error", "The ADI state could not be saved.");
        }
    }

    std::unique_ptr<macadi::CoreAdi> core_;
    std::optional<uint32_t> pending_;
    NSString *statePath_;
    int lock_ = -1;
    bool failed_ = false;
};

NSDictionary *failure(const char *code, const char *message) {
    return @{@"ok": @NO, @"code": [NSString stringWithUTF8String:code],
             @"message": [NSString stringWithUTF8String:message]};
}

NSDictionary *process(Service &service, const std::string &line, bool tooLong) {
    if (tooLong || line.empty()) return failure("invalid_request", "Invalid ADI request length.");
    NSData *data = [NSData dataWithBytes:line.data() length:line.size()];
    id input = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
    if (![input isKindOfClass:[NSDictionary class]]) {
        return failure("invalid_request", "An ADI request must be a JSON object.");
    }
    try {
        return service.request(input);
    } catch (const RequestError &error) {
        return failure(error.code, error.what());
    } catch (const macadi::NotProvisioned &) {
        return failure("not_provisioned", "The ADI identity has not been provisioned.");
    } catch (const std::exception &) {
        return failure("emulator_error", "CoreADI could not complete this operation.");
    }
}

bool readLine(std::string &line, bool &tooLong) {
    line.clear();
    tooLong = false;
    for (int character; (character = std::cin.get()) != EOF;) {
        if (character == '\n') return true;
        if (line.size() < maximumMessage) line.push_back(static_cast<char>(character));
        else tooLong = true;
    }
    return !line.empty() || tooLong;
}
}

int main() {
    umask(0077);
    Service service;
    std::string line;
    bool tooLong;
    while (readLine(line, tooLong)) {
        @autoreleasepool {
            NSDictionary *result = process(service, line, tooLong);
            NSData *json = [NSJSONSerialization dataWithJSONObject:result options:0 error:nil];
            if (!json || fwrite(json.bytes, 1, json.length, stdout) != json.length
                || fputc('\n', stdout) == EOF || fflush(stdout) != 0) {
                return 1;
            }
        }
    }
    return 0;
}
