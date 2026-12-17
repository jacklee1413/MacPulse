#import <Foundation/Foundation.h>
#import <IOKit/IOKitLib.h>
#import <IOKit/storage/nvme/NVMeSMARTLibExternal.h>
#import <CommonCrypto/CommonDigest.h>
#import "Bridge.h"

static id property(io_service_t service, CFStringRef key) {
    return CFBridgingRelease(IORegistryEntryCreateCFProperty(service, key, NULL, 0));
}

// Refuse to compare an external or ambiguous controller against the internal SSD.
static io_service_t internalDevice(void) {
    io_iterator_t iter = IO_OBJECT_NULL;
    if (IOServiceGetMatchingServices(kIOMainPortDefault,
        IOServiceMatching("IONVMeBlockStorageDevice"), &iter) != KERN_SUCCESS) return 0;
    io_service_t candidate, found = IO_OBJECT_NULL;
    while ((candidate = IOIteratorNext(iter))) {
        NSDictionary *info = property(candidate, CFSTR("Protocol Characteristics"));
        if (![info isKindOfClass:NSDictionary.class] ||
            ![info[@"Physical Interconnect Location"] isEqual:@"Internal"]) {
            IOObjectRelease(candidate);
            continue;
        }
        if (found) {
            IOObjectRelease(candidate);
            IOObjectRelease(found);
            found = IO_OBJECT_NULL;
            break;
        }
        found = candidate;
    }
    IOObjectRelease(iter);
    return found;
}

SSDData ssdRead(void) {
    SSDData sample = {0};
    io_service_t service = internalDevice();
    if (!service) return sample;
    NSDictionary *info = property(service, CFSTR("Device Characteristics"));
    NSString *serial = [info isKindOfClass:NSDictionary.class] ? info[@"Serial Number"] : nil;
    if (![serial isKindOfClass:NSString.class] || !serial.length) {
        IOObjectRelease(service);
        return sample;
    }
    NSData *key = [[@"HeatTrail/SSD/1/" stringByAppendingString:serial] dataUsingEncoding:NSUTF8StringEncoding];
    unsigned char digest[CC_SHA256_DIGEST_LENGTH];
    CC_SHA256(key.bytes, (CC_LONG)key.length, digest);
    memcpy(sample.identity, digest, sizeof(sample.identity));

    IOCFPlugInInterface **plug = NULL;
    IONVMeSMARTInterface **device = NULL;
    SInt32 score = 0;
    IOReturn status = IOCreatePlugInInterfaceForService(service, kIONVMeSMARTUserClientTypeID,
        kIOCFPlugInInterfaceID, &plug, &score);
    IOObjectRelease(service);
    if (!plug) return sample;
    NVMeSMARTData data = {0};
    if (!status && (*plug)->QueryInterface(plug, CFUUIDGetUUIDBytes(kIONVMeSMARTInterfaceID),
                                           (LPVOID *)&device) == 0 && device) {
        status = (*device)->SMARTReadData(device, &data);
        if (!status && !data.UNSAFE_SHUTDOWNS[1] && !data.MEDIA_ERRORS[1] && !data.POWER_CYCLES[1]) {
            sample.unsafeShutdowns = data.UNSAFE_SHUTDOWNS[0];
            sample.mediaErrors = data.MEDIA_ERRORS[0];
            sample.powerCycles = data.POWER_CYCLES[0];
            // SMART counters are 128-bit. An unrepresentable hours value must
            // not interrupt the existing unsafe-shutdown history.
            if (!data.POWER_ON_HOURS[1]) {
                sample.powerOnHours = data.POWER_ON_HOURS[0];
                sample.hasPowerOnHours = 1;
            }
            sample.warning = data.CRITICAL_WARNING;
            sample.valid = 1;
        }
    }
    if (device) (*device)->Release(device);
    IODestroyPlugInInterface(plug);
    return sample;
}
