#include <CoreAudio/AudioServerPlugIn.h>
#include <CoreFoundation/CoreFoundation.h>
#include <mach/mach_time.h>
#include <os/log.h>
#include <pthread.h>
#include <fcntl.h>
#include <errno.h>
#include <sys/mman.h>
#include <sys/stat.h>
#include <unistd.h>
#include <math.h>
#include <string.h>
#include <stdatomic.h>

#include "../Sources/CZH3Shared/include/ZH3SharedRing.h"

#define kObjectID_PlugIn        kAudioObjectPlugInObject
#define kObjectID_Device        2
#define kObjectID_Stream_Output 3
#define kObjectID_Volume_Output 4
#define kObjectID_Mute_Output   5

#define kDevice_UID             "ZH3Audio_UID"
#define kDevice_ModelUID        "ZH3Audio_ModelUID"
#define kDevice_Name            "ZH3 Audio"
#define kDevice_Manufacturer    "Fosi ZH3 Bridge"

#define kVolume_MinDB           (-48.0f)
#define kVolume_MaxDB           (0.0f)

static const Float64 kSupportedRates[] = {
    44100.0, 48000.0, 88200.0, 96000.0,
    176400.0, 192000.0, 352800.0, 384000.0,
    705600.0, 768000.0
};
#define kNumSupportedRates (sizeof(kSupportedRates) / sizeof(kSupportedRates[0]))

static pthread_mutex_t gStateMutex = PTHREAD_MUTEX_INITIALIZER;
static AudioServerPlugInHostRef gHost = NULL;
static UInt32 gRefCount = 0;

static Float64 gSampleRate = 48000.0;
static UInt32 gIOClients = 0;
static _Atomic bool gIORunning = false;
static Float32 gVolumeScalar = 1.0f;
static UInt32 gMuteValue = 0;

static float gSmoothedGain = 1.0f;
static Float64 gHostTicksPerFrame = 0.0;
static Float64 gHostTicksPerSecond = 0.0;
static UInt64 gAnchorHostTime = 0;
static Float64 gAnchorSampleTime = 0.0;

static ZH3SharedRing* gRing = NULL;
static int gShmFD = -1;

static os_log_t zh3_driver_log(void) {
    static os_log_t log = NULL;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        log = os_log_create("com.fosizh3.ZH3Audio", "driver");
    });
    return log;
}

static float scalar_to_linear(Float32 s) {
    if (s <= 0.0001f) return 0.0f;
    if (s >= 1.0f) return 1.0f;
    return (float)(s * s);
}

static Float32 scalar_to_db(Float32 s) {
    if (s <= 0.0001f) return kVolume_MinDB;
    if (s >= 1.0f) return kVolume_MaxDB;
    Float32 db = 40.0f * log10f(s);
    if (db < kVolume_MinDB) return kVolume_MinDB;
    if (db > kVolume_MaxDB) return kVolume_MaxDB;
    return db;
}

static Float32 db_to_scalar(Float32 db) {
    if (db <= kVolume_MinDB) return 0.0f;
    if (db >= kVolume_MaxDB) return 1.0f;
    return powf(10.0f, db / 40.0f);
}

static void update_clock_constants(Float64 rate) {
    struct mach_timebase_info tb;
    mach_timebase_info(&tb);
    gHostTicksPerSecond = 1.0e9 * ((Float64)tb.denom / (Float64)tb.numer);
    gHostTicksPerFrame = gHostTicksPerSecond / rate;
}

static UInt32 zero_timestamp_period_frames(Float64 rate) {
    UInt32 periodFrames = (UInt32)(rate / 100.0);
    if (periodFrames < 512) periodFrames = 512;
    return periodFrames;
}

static void notify_property_changed(AudioObjectID objID, AudioObjectPropertySelector sel, AudioObjectPropertyScope scope, AudioObjectPropertyElement elem) {
    if (gHost != NULL && gHost->PropertiesChanged != NULL) {
        AudioObjectPropertyAddress addr = { sel, scope, elem };
        gHost->PropertiesChanged(gHost, objID, 1, &addr);
    }
}

static void init_shared_ring(void) {
    if (gRing != NULL) return;
    mode_t oldMask = umask(0);
    int fd = shm_open(ZH3_SHM_NAME, O_CREAT | O_RDWR, 0644);
    int openErr = errno;
    umask(oldMask);
    if (fd < 0) {
        os_log_error(zh3_driver_log(), "ZH3Audio shm_open(%{public}s) failed errno=%d", ZH3_SHM_NAME, openErr);
        return;
    }

    if (ftruncate(fd, (off_t)sizeof(ZH3SharedRing)) != 0) {
        int truncErr = errno;
        os_log_error(zh3_driver_log(), "ZH3Audio ftruncate(%{public}s) failed errno=%d", ZH3_SHM_NAME, truncErr);
        close(fd);
        return;
    }

    void* ptr = mmap(NULL, sizeof(ZH3SharedRing), PROT_READ | PROT_WRITE, MAP_SHARED, fd, 0);
    if (ptr == MAP_FAILED) {
        int mmapErr = errno;
        os_log_error(zh3_driver_log(), "ZH3Audio mmap(%{public}s) failed errno=%d", ZH3_SHM_NAME, mmapErr);
        close(fd);
        return;
    }

    gShmFD = fd;
    gRing = (ZH3SharedRing*)ptr;
    memset(gRing, 0, sizeof(ZH3SharedRing));
    gRing->magic = ZH3_RING_MAGIC;
    gRing->version = ZH3_RING_VERSION;
    atomic_store_explicit(&gRing->sampleRateHz, (uint32_t)gSampleRate, memory_order_release);
    atomic_store_explicit(&gRing->isRunning, 0u, memory_order_release);
    atomic_store_explicit(&gRing->generation, 1u, memory_order_release);
    atomic_store_explicit(&gRing->volumeMilli, (uint32_t)(gVolumeScalar * 1000.0f), memory_order_release);
    atomic_store_explicit(&gRing->isMuted, gMuteValue, memory_order_release);
    os_log(zh3_driver_log(), "ZH3Audio init_shared_ring ready: %{public}s rate=%u", ZH3_SHM_NAME, (uint32_t)gSampleRate);
}

static void destroy_shared_ring(void) {
    if (gRing != NULL) {
        atomic_store_explicit(&gRing->isRunning, 0u, memory_order_release);
        munmap(gRing, sizeof(ZH3SharedRing));
        gRing = NULL;
    }
    if (gShmFD >= 0) {
        close(gShmFD);
        gShmFD = -1;
    }
}

static HRESULT Driver_QueryInterface(void* inDriver, REFIID inUUID, LPVOID* outInterface) {
    if (outInterface == NULL) return kAudioHardwareIllegalOperationError;
    CFUUIDRef req = CFUUIDCreateFromUUIDBytes(NULL, inUUID);
    if (req == NULL) {
        *outInterface = NULL;
        return E_NOINTERFACE;
    }
    Boolean match = CFEqual(req, kAudioServerPlugInDriverInterfaceUUID) || CFEqual(req, IUnknownUUID);
    CFRelease(req);
    if (!match) {
        *outInterface = NULL;
        return E_NOINTERFACE;
    }
    pthread_mutex_lock(&gStateMutex);
    gRefCount++;
    pthread_mutex_unlock(&gStateMutex);
    *outInterface = inDriver;
    return S_OK;
}

static ULONG Driver_AddRef(void* inDriver) {
    (void)inDriver;
    pthread_mutex_lock(&gStateMutex);
    UInt32 c = ++gRefCount;
    pthread_mutex_unlock(&gStateMutex);
    return c;
}

static ULONG Driver_Release(void* inDriver) {
    (void)inDriver;
    pthread_mutex_lock(&gStateMutex);
    UInt32 c = (gRefCount > 0) ? --gRefCount : 0;
    if (c == 0) {
        destroy_shared_ring();
    }
    pthread_mutex_unlock(&gStateMutex);
    return c;
}

static OSStatus Driver_Initialize(AudioServerPlugInDriverRef inDriver, AudioServerPlugInHostRef inHost) {
    (void)inDriver;
    pthread_mutex_lock(&gStateMutex);
    gHost = inHost;
    update_clock_constants(gSampleRate);
    init_shared_ring();
    pthread_mutex_unlock(&gStateMutex);
    return kAudioHardwareNoError;
}

static OSStatus Driver_CreateDevice(AudioServerPlugInDriverRef inDriver, CFDictionaryRef inDescription, const AudioServerPlugInClientInfo* inClientInfo, AudioObjectID* outDeviceObjectID) {
    (void)inDriver; (void)inDescription; (void)inClientInfo; (void)outDeviceObjectID;
    return kAudioHardwareUnsupportedOperationError;
}

static OSStatus Driver_DestroyDevice(AudioServerPlugInDriverRef inDriver, AudioObjectID inDeviceObjectID) {
    (void)inDriver; (void)inDeviceObjectID;
    return kAudioHardwareUnsupportedOperationError;
}

static OSStatus Driver_AddDeviceClient(AudioServerPlugInDriverRef inDriver, AudioObjectID inDeviceObjectID, const AudioServerPlugInClientInfo* inClientInfo) {
    (void)inDriver; (void)inDeviceObjectID; (void)inClientInfo;
    return kAudioHardwareNoError;
}

static OSStatus Driver_RemoveDeviceClient(AudioServerPlugInDriverRef inDriver, AudioObjectID inDeviceObjectID, const AudioServerPlugInClientInfo* inClientInfo) {
    (void)inDriver; (void)inDeviceObjectID; (void)inClientInfo;
    return kAudioHardwareNoError;
}

static OSStatus Driver_PerformDeviceConfigurationChange(AudioServerPlugInDriverRef inDriver, AudioObjectID inDeviceObjectID, UInt64 inChangeAction, void* inChangeInfo) {
    (void)inDriver; (void)inDeviceObjectID; (void)inChangeInfo;
    if (inChangeAction > 0) {
        Float64 newRate = (Float64)inChangeAction;
        pthread_mutex_lock(&gStateMutex);
        gSampleRate = newRate;
        update_clock_constants(gSampleRate);
        if (gRing != NULL) {
            atomic_store_explicit(&gRing->sampleRateHz, (uint32_t)gSampleRate, memory_order_release);
            atomic_fetch_add_explicit(&gRing->generation, 1u, memory_order_acq_rel);
        }
        pthread_mutex_unlock(&gStateMutex);
        notify_property_changed(kObjectID_Device, kAudioDevicePropertyNominalSampleRate, kAudioObjectPropertyScopeGlobal, kAudioObjectPropertyElementMain);
        notify_property_changed(kObjectID_Stream_Output, kAudioStreamPropertyPhysicalFormat, kAudioObjectPropertyScopeGlobal, kAudioObjectPropertyElementMain);
        notify_property_changed(kObjectID_Stream_Output, kAudioStreamPropertyVirtualFormat, kAudioObjectPropertyScopeGlobal, kAudioObjectPropertyElementMain);
    }
    return kAudioHardwareNoError;
}

static OSStatus Driver_AbortDeviceConfigurationChange(AudioServerPlugInDriverRef inDriver, AudioObjectID inDeviceObjectID, UInt64 inChangeAction, void* inChangeInfo) {
    (void)inDriver; (void)inDeviceObjectID; (void)inChangeAction; (void)inChangeInfo;
    return kAudioHardwareNoError;
}

static Boolean Driver_HasProperty(AudioServerPlugInDriverRef inDriver, AudioObjectID inObjectID, pid_t inClientProcessID, const AudioObjectPropertyAddress* inAddress) {
    (void)inDriver; (void)inClientProcessID;
    if (inAddress == NULL) return false;
    AudioObjectPropertySelector sel = inAddress->mSelector;
    AudioObjectPropertyScope scope = inAddress->mScope;
    AudioObjectPropertyElement elem = inAddress->mElement;

    switch (inObjectID) {
        case kObjectID_PlugIn:
            switch (sel) {
                case kAudioObjectPropertyBaseClass:
                case kAudioObjectPropertyClass:
                case kAudioObjectPropertyOwner:
                case kAudioObjectPropertyManufacturer:
                case kAudioObjectPropertyOwnedObjects:
                case kAudioPlugInPropertyDeviceList:
                case kAudioPlugInPropertyTranslateUIDToDevice:
                case kAudioPlugInPropertyResourceBundle:
                    return true;
                default:
                    return false;
            }
        case kObjectID_Device:
            switch (sel) {
                case kAudioObjectPropertyBaseClass:
                case kAudioObjectPropertyClass:
                case kAudioObjectPropertyOwner:
                case kAudioObjectPropertyName:
                case kAudioObjectPropertyManufacturer:
                case kAudioObjectPropertyOwnedObjects:
                case kAudioDevicePropertyDeviceUID:
                case kAudioDevicePropertyModelUID:
                case kAudioDevicePropertyTransportType:
                case kAudioDevicePropertyRelatedDevices:
                case kAudioDevicePropertyClockDomain:
                case kAudioDevicePropertyDeviceIsAlive:
                case kAudioDevicePropertyDeviceIsRunning:
                case kAudioDevicePropertyDeviceCanBeDefaultDevice:
                case kAudioDevicePropertyDeviceCanBeDefaultSystemDevice:
                case kAudioDevicePropertyLatency:
                case kAudioDevicePropertyStreams:
                case kAudioObjectPropertyControlList:
                case kAudioDevicePropertySafetyOffset:
                case kAudioDevicePropertyNominalSampleRate:
                case kAudioDevicePropertyAvailableNominalSampleRates:
                case kAudioDevicePropertyIsHidden:
                case kAudioDevicePropertyZeroTimeStampPeriod:
                case kAudioDevicePropertyPreferredChannelsForStereo:
                case kAudioDevicePropertyPreferredChannelLayout:
                    return true;
                default:
                    return false;
            }
        case kObjectID_Stream_Output:
            switch (sel) {
                case kAudioObjectPropertyBaseClass:
                case kAudioObjectPropertyClass:
                case kAudioObjectPropertyOwner:
                case kAudioStreamPropertyIsActive:
                case kAudioStreamPropertyDirection:
                case kAudioStreamPropertyTerminalType:
                case kAudioStreamPropertyStartingChannel:
                case kAudioStreamPropertyLatency:
                case kAudioStreamPropertyVirtualFormat:
                case kAudioStreamPropertyPhysicalFormat:
                case kAudioStreamPropertyAvailableVirtualFormats:
                case kAudioStreamPropertyAvailablePhysicalFormats:
                    return true;
                default:
                    return false;
            }
        case kObjectID_Volume_Output:
            if (scope != kAudioObjectPropertyScopeOutput && scope != kAudioObjectPropertyScopeGlobal) return false;
            if (elem != kAudioObjectPropertyElementMain && elem != 0) return false;
            switch (sel) {
                case kAudioObjectPropertyBaseClass:
                case kAudioObjectPropertyClass:
                case kAudioObjectPropertyOwner:
                case kAudioControlPropertyScope:
                case kAudioControlPropertyElement:
                case kAudioLevelControlPropertyScalarValue:
                case kAudioLevelControlPropertyDecibelValue:
                case kAudioLevelControlPropertyDecibelRange:
                case kAudioLevelControlPropertyConvertScalarToDecibels:
                case kAudioLevelControlPropertyConvertDecibelsToScalar:
                    return true;
                default:
                    return false;
            }
        case kObjectID_Mute_Output:
            if (scope != kAudioObjectPropertyScopeOutput && scope != kAudioObjectPropertyScopeGlobal) return false;
            if (elem != kAudioObjectPropertyElementMain && elem != 0) return false;
            switch (sel) {
                case kAudioObjectPropertyBaseClass:
                case kAudioObjectPropertyClass:
                case kAudioObjectPropertyOwner:
                case kAudioControlPropertyScope:
                case kAudioControlPropertyElement:
                case kAudioBooleanControlPropertyValue:
                    return true;
                default:
                    return false;
            }
        default:
            return false;
    }
}

static OSStatus Driver_IsPropertySettable(AudioServerPlugInDriverRef inDriver, AudioObjectID inObjectID, pid_t inClientProcessID, const AudioObjectPropertyAddress* inAddress, Boolean* outIsSettable) {
    (void)inDriver; (void)inClientProcessID;
    if (inAddress == NULL || outIsSettable == NULL) return kAudioHardwareIllegalOperationError;
    *outIsSettable = false;
    switch (inObjectID) {
        case kObjectID_Device:
            if (inAddress->mSelector == kAudioDevicePropertyNominalSampleRate) {
                *outIsSettable = true;
            }
            return kAudioHardwareNoError;
        case kObjectID_Stream_Output:
            if (inAddress->mSelector == kAudioStreamPropertyVirtualFormat ||
                inAddress->mSelector == kAudioStreamPropertyPhysicalFormat) {
                *outIsSettable = true;
            }
            return kAudioHardwareNoError;
        case kObjectID_Volume_Output:
            if (inAddress->mSelector == kAudioLevelControlPropertyScalarValue ||
                inAddress->mSelector == kAudioLevelControlPropertyDecibelValue) {
                *outIsSettable = true;
            }
            return kAudioHardwareNoError;
        case kObjectID_Mute_Output:
            if (inAddress->mSelector == kAudioBooleanControlPropertyValue) {
                *outIsSettable = true;
            }
            return kAudioHardwareNoError;
        default:
            return kAudioHardwareNoError;
    }
}

static OSStatus Driver_GetPropertyDataSize(AudioServerPlugInDriverRef inDriver, AudioObjectID inObjectID, pid_t inClientProcessID, const AudioObjectPropertyAddress* inAddress, UInt32 inQualifierDataSize, const void* inQualifierData, UInt32* outDataSize) {
    (void)inDriver; (void)inClientProcessID; (void)inQualifierDataSize; (void)inQualifierData;
    if (inAddress == NULL || outDataSize == NULL) return kAudioHardwareIllegalOperationError;
    *outDataSize = 0;

    switch (inObjectID) {
        case kObjectID_PlugIn:
            switch (inAddress->mSelector) {
                case kAudioObjectPropertyBaseClass:
                case kAudioObjectPropertyClass:
                case kAudioObjectPropertyOwner:
                    *outDataSize = sizeof(AudioObjectID);
                    return kAudioHardwareNoError;
                case kAudioObjectPropertyManufacturer:
                case kAudioPlugInPropertyResourceBundle:
                    *outDataSize = sizeof(CFStringRef);
                    return kAudioHardwareNoError;
                case kAudioObjectPropertyOwnedObjects:
                case kAudioPlugInPropertyDeviceList:
                    *outDataSize = sizeof(AudioObjectID);
                    return kAudioHardwareNoError;
                case kAudioPlugInPropertyTranslateUIDToDevice:
                    *outDataSize = sizeof(AudioObjectID);
                    return kAudioHardwareNoError;
                default:
                    return kAudioHardwareUnknownPropertyError;
            }
        case kObjectID_Device:
            switch (inAddress->mSelector) {
                case kAudioObjectPropertyBaseClass:
                case kAudioObjectPropertyClass:
                case kAudioObjectPropertyOwner:
                case kAudioDevicePropertyTransportType:
                case kAudioDevicePropertyClockDomain:
                case kAudioDevicePropertyDeviceIsAlive:
                case kAudioDevicePropertyDeviceIsRunning:
                case kAudioDevicePropertyDeviceCanBeDefaultDevice:
                case kAudioDevicePropertyDeviceCanBeDefaultSystemDevice:
                case kAudioDevicePropertyLatency:
                case kAudioDevicePropertySafetyOffset:
                case kAudioDevicePropertyIsHidden:
                case kAudioDevicePropertyZeroTimeStampPeriod:
                case kAudioDevicePropertyRelatedDevices:
                    *outDataSize = sizeof(UInt32);
                    return kAudioHardwareNoError;
                case kAudioObjectPropertyName:
                case kAudioObjectPropertyManufacturer:
                case kAudioDevicePropertyDeviceUID:
                case kAudioDevicePropertyModelUID:
                    *outDataSize = sizeof(CFStringRef);
                    return kAudioHardwareNoError;
                case kAudioObjectPropertyOwnedObjects:
                    if (inAddress->mScope == kAudioObjectPropertyScopeInput) {
                        *outDataSize = 0;
                    } else {
                        *outDataSize = 3 * sizeof(AudioObjectID);
                    }
                    return kAudioHardwareNoError;
                case kAudioObjectPropertyControlList:
                    if (inAddress->mScope == kAudioObjectPropertyScopeInput) {
                        *outDataSize = 0;
                    } else {
                        *outDataSize = 2 * sizeof(AudioObjectID);
                    }
                    return kAudioHardwareNoError;
                case kAudioDevicePropertyStreams:
                    if (inAddress->mScope == kAudioObjectPropertyScopeInput) {
                        *outDataSize = 0;
                    } else {
                        *outDataSize = sizeof(AudioObjectID);
                    }
                    return kAudioHardwareNoError;
                case kAudioDevicePropertyNominalSampleRate:
                    *outDataSize = sizeof(Float64);
                    return kAudioHardwareNoError;
                case kAudioDevicePropertyAvailableNominalSampleRates:
                    *outDataSize = (UInt32)(kNumSupportedRates * sizeof(AudioValueRange));
                    return kAudioHardwareNoError;
                case kAudioDevicePropertyPreferredChannelsForStereo:
                    *outDataSize = 2 * sizeof(UInt32);
                    return kAudioHardwareNoError;
                case kAudioDevicePropertyPreferredChannelLayout:
                    *outDataSize = offsetof(AudioChannelLayout, mChannelDescriptions) + 2 * sizeof(AudioChannelDescription);
                    return kAudioHardwareNoError;
                default:
                    return kAudioHardwareUnknownPropertyError;
            }
        case kObjectID_Stream_Output:
            switch (inAddress->mSelector) {
                case kAudioObjectPropertyBaseClass:
                case kAudioObjectPropertyClass:
                case kAudioObjectPropertyOwner:
                case kAudioStreamPropertyIsActive:
                case kAudioStreamPropertyDirection:
                case kAudioStreamPropertyTerminalType:
                case kAudioStreamPropertyStartingChannel:
                case kAudioStreamPropertyLatency:
                    *outDataSize = sizeof(UInt32);
                    return kAudioHardwareNoError;
                case kAudioStreamPropertyVirtualFormat:
                case kAudioStreamPropertyPhysicalFormat:
                    *outDataSize = sizeof(AudioStreamBasicDescription);
                    return kAudioHardwareNoError;
                case kAudioStreamPropertyAvailableVirtualFormats:
                case kAudioStreamPropertyAvailablePhysicalFormats:
                    *outDataSize = (UInt32)(kNumSupportedRates * sizeof(AudioStreamRangedDescription));
                    return kAudioHardwareNoError;
                default:
                    return kAudioHardwareUnknownPropertyError;
            }
        case kObjectID_Volume_Output:
            switch (inAddress->mSelector) {
                case kAudioObjectPropertyBaseClass:
                case kAudioObjectPropertyClass:
                case kAudioObjectPropertyOwner:
                case kAudioControlPropertyScope:
                case kAudioControlPropertyElement:
                    *outDataSize = sizeof(UInt32);
                    return kAudioHardwareNoError;
                case kAudioLevelControlPropertyScalarValue:
                case kAudioLevelControlPropertyDecibelValue:
                case kAudioLevelControlPropertyConvertScalarToDecibels:
                case kAudioLevelControlPropertyConvertDecibelsToScalar:
                    *outDataSize = sizeof(Float32);
                    return kAudioHardwareNoError;
                case kAudioLevelControlPropertyDecibelRange:
                    *outDataSize = sizeof(AudioValueRange);
                    return kAudioHardwareNoError;
                default:
                    return kAudioHardwareUnknownPropertyError;
            }
        case kObjectID_Mute_Output:
            switch (inAddress->mSelector) {
                case kAudioObjectPropertyBaseClass:
                case kAudioObjectPropertyClass:
                case kAudioObjectPropertyOwner:
                case kAudioControlPropertyScope:
                case kAudioControlPropertyElement:
                case kAudioBooleanControlPropertyValue:
                    *outDataSize = sizeof(UInt32);
                    return kAudioHardwareNoError;
                default:
                    return kAudioHardwareUnknownPropertyError;
            }
        default:
            return kAudioHardwareBadObjectError;
    }
}

static void fill_asbd(AudioStreamBasicDescription* asbd, Float64 rate) {
    memset(asbd, 0, sizeof(*asbd));
    asbd->mSampleRate = rate;
    asbd->mFormatID = kAudioFormatLinearPCM;
    asbd->mFormatFlags = kAudioFormatFlagIsFloat | kAudioFormatFlagsNativeEndian | kAudioFormatFlagIsPacked;
    asbd->mBytesPerPacket = 8;
    asbd->mFramesPerPacket = 1;
    asbd->mBytesPerFrame = 8;
    asbd->mChannelsPerFrame = 2;
    asbd->mBitsPerChannel = 32;
}

static OSStatus Driver_GetPropertyData(AudioServerPlugInDriverRef inDriver, AudioObjectID inObjectID, pid_t inClientProcessID, const AudioObjectPropertyAddress* inAddress, UInt32 inQualifierDataSize, const void* inQualifierData, UInt32 inDataSize, UInt32* outDataSize, void* outData) {
    (void)inDriver; (void)inClientProcessID;
    if (inAddress == NULL || outDataSize == NULL || outData == NULL) return kAudioHardwareIllegalOperationError;

    switch (inObjectID) {
        case kObjectID_PlugIn:
            switch (inAddress->mSelector) {
                case kAudioObjectPropertyBaseClass:
                    if (inDataSize < sizeof(AudioClassID)) return kAudioHardwareBadPropertySizeError;
                    *((AudioClassID*)outData) = kAudioObjectClassID;
                    *outDataSize = sizeof(AudioClassID);
                    return kAudioHardwareNoError;
                case kAudioObjectPropertyClass:
                    if (inDataSize < sizeof(AudioClassID)) return kAudioHardwareBadPropertySizeError;
                    *((AudioClassID*)outData) = kAudioPlugInClassID;
                    *outDataSize = sizeof(AudioClassID);
                    return kAudioHardwareNoError;
                case kAudioObjectPropertyOwner:
                    if (inDataSize < sizeof(AudioObjectID)) return kAudioHardwareBadPropertySizeError;
                    *((AudioObjectID*)outData) = ((AudioObjectID)1); /* kAudioObjectSystemObject */
                    *outDataSize = sizeof(AudioObjectID);
                    return kAudioHardwareNoError;
                case kAudioObjectPropertyManufacturer:
                    if (inDataSize < sizeof(CFStringRef)) return kAudioHardwareBadPropertySizeError;
                    *((CFStringRef*)outData) = CFSTR(kDevice_Manufacturer);
                    *outDataSize = sizeof(CFStringRef);
                    return kAudioHardwareNoError;
                case kAudioPlugInPropertyResourceBundle:
                    if (inDataSize < sizeof(CFStringRef)) return kAudioHardwareBadPropertySizeError;
                    *((CFStringRef*)outData) = CFSTR("");
                    *outDataSize = sizeof(CFStringRef);
                    return kAudioHardwareNoError;
                case kAudioObjectPropertyOwnedObjects:
                case kAudioPlugInPropertyDeviceList:
                    if (inDataSize < sizeof(AudioObjectID)) return kAudioHardwareBadPropertySizeError;
                    *((AudioObjectID*)outData) = kObjectID_Device;
                    *outDataSize = sizeof(AudioObjectID);
                    return kAudioHardwareNoError;
                case kAudioPlugInPropertyTranslateUIDToDevice: {
                    if (inDataSize < sizeof(AudioObjectID) || inQualifierDataSize < sizeof(CFStringRef) || inQualifierData == NULL) {
                        return kAudioHardwareBadPropertySizeError;
                    }
                    CFStringRef q = *((const CFStringRef*)inQualifierData);
                    *((AudioObjectID*)outData) = (q != NULL && CFEqual(q, CFSTR(kDevice_UID))) ? kObjectID_Device : kAudioObjectUnknown;
                    *outDataSize = sizeof(AudioObjectID);
                    return kAudioHardwareNoError;
                }
                default:
                    return kAudioHardwareUnknownPropertyError;
            }

        case kObjectID_Device:
            switch (inAddress->mSelector) {
                case kAudioObjectPropertyBaseClass:
                    if (inDataSize < sizeof(AudioClassID)) return kAudioHardwareBadPropertySizeError;
                    *((AudioClassID*)outData) = kAudioObjectClassID;
                    *outDataSize = sizeof(AudioClassID);
                    return kAudioHardwareNoError;
                case kAudioObjectPropertyClass:
                    if (inDataSize < sizeof(AudioClassID)) return kAudioHardwareBadPropertySizeError;
                    *((AudioClassID*)outData) = kAudioDeviceClassID;
                    *outDataSize = sizeof(AudioClassID);
                    return kAudioHardwareNoError;
                case kAudioObjectPropertyOwner:
                    if (inDataSize < sizeof(AudioObjectID)) return kAudioHardwareBadPropertySizeError;
                    *((AudioObjectID*)outData) = kObjectID_PlugIn;
                    *outDataSize = sizeof(AudioObjectID);
                    return kAudioHardwareNoError;
                case kAudioObjectPropertyName:
                    if (inDataSize < sizeof(CFStringRef)) return kAudioHardwareBadPropertySizeError;
                    *((CFStringRef*)outData) = CFSTR(kDevice_Name);
                    *outDataSize = sizeof(CFStringRef);
                    return kAudioHardwareNoError;
                case kAudioObjectPropertyManufacturer:
                    if (inDataSize < sizeof(CFStringRef)) return kAudioHardwareBadPropertySizeError;
                    *((CFStringRef*)outData) = CFSTR(kDevice_Manufacturer);
                    *outDataSize = sizeof(CFStringRef);
                    return kAudioHardwareNoError;
                case kAudioDevicePropertyDeviceUID:
                    if (inDataSize < sizeof(CFStringRef)) return kAudioHardwareBadPropertySizeError;
                    *((CFStringRef*)outData) = CFSTR(kDevice_UID);
                    *outDataSize = sizeof(CFStringRef);
                    return kAudioHardwareNoError;
                case kAudioDevicePropertyModelUID:
                    if (inDataSize < sizeof(CFStringRef)) return kAudioHardwareBadPropertySizeError;
                    *((CFStringRef*)outData) = CFSTR(kDevice_ModelUID);
                    *outDataSize = sizeof(CFStringRef);
                    return kAudioHardwareNoError;
                case kAudioDevicePropertyTransportType:
                    if (inDataSize < sizeof(UInt32)) return kAudioHardwareBadPropertySizeError;
                    *((UInt32*)outData) = kAudioDeviceTransportTypeVirtual;
                    *outDataSize = sizeof(UInt32);
                    return kAudioHardwareNoError;
                case kAudioDevicePropertyRelatedDevices:
                    if (inDataSize < sizeof(AudioObjectID)) return kAudioHardwareBadPropertySizeError;
                    *((AudioObjectID*)outData) = kObjectID_Device;
                    *outDataSize = sizeof(AudioObjectID);
                    return kAudioHardwareNoError;
                case kAudioDevicePropertyClockDomain:
                    if (inDataSize < sizeof(UInt32)) return kAudioHardwareBadPropertySizeError;
                    *((UInt32*)outData) = 0;
                    *outDataSize = sizeof(UInt32);
                    return kAudioHardwareNoError;
                case kAudioDevicePropertyDeviceIsAlive:
                    if (inDataSize < sizeof(UInt32)) return kAudioHardwareBadPropertySizeError;
                    *((UInt32*)outData) = 1;
                    *outDataSize = sizeof(UInt32);
                    return kAudioHardwareNoError;
                case kAudioDevicePropertyDeviceIsRunning:
                    if (inDataSize < sizeof(UInt32)) return kAudioHardwareBadPropertySizeError;
                    *((UInt32*)outData) = atomic_load_explicit(&gIORunning, memory_order_acquire) ? 1 : 0;
                    *outDataSize = sizeof(UInt32);
                    return kAudioHardwareNoError;
                case kAudioDevicePropertyDeviceCanBeDefaultDevice:
                case kAudioDevicePropertyDeviceCanBeDefaultSystemDevice:
                    if (inDataSize < sizeof(UInt32)) return kAudioHardwareBadPropertySizeError;
                    *((UInt32*)outData) = (inAddress->mScope == kAudioObjectPropertyScopeInput) ? 0 : 1;
                    *outDataSize = sizeof(UInt32);
                    return kAudioHardwareNoError;
                case kAudioDevicePropertyLatency:
                case kAudioDevicePropertySafetyOffset:
                case kAudioDevicePropertyIsHidden:
                    if (inDataSize < sizeof(UInt32)) return kAudioHardwareBadPropertySizeError;
                    *((UInt32*)outData) = 0;
                    *outDataSize = sizeof(UInt32);
                    return kAudioHardwareNoError;
                case kAudioDevicePropertyZeroTimeStampPeriod:
                    if (inDataSize < sizeof(UInt32)) return kAudioHardwareBadPropertySizeError;
                    pthread_mutex_lock(&gStateMutex);
                    *((UInt32*)outData) = zero_timestamp_period_frames(gSampleRate);
                    pthread_mutex_unlock(&gStateMutex);
                    *outDataSize = sizeof(UInt32);
                    return kAudioHardwareNoError;
                case kAudioDevicePropertyStreams:
                    if (inAddress->mScope == kAudioObjectPropertyScopeInput) {
                        *outDataSize = 0;
                        return kAudioHardwareNoError;
                    }
                    if (inDataSize < sizeof(AudioObjectID)) return kAudioHardwareBadPropertySizeError;
                    *((AudioObjectID*)outData) = kObjectID_Stream_Output;
                    *outDataSize = sizeof(AudioObjectID);
                    return kAudioHardwareNoError;
                case kAudioObjectPropertyOwnedObjects: {
                    if (inAddress->mScope == kAudioObjectPropertyScopeInput) {
                        *outDataSize = 0;
                        return kAudioHardwareNoError;
                    }
                    AudioObjectID objs[3] = { kObjectID_Stream_Output, kObjectID_Volume_Output, kObjectID_Mute_Output };
                    UInt32 n = inDataSize / sizeof(AudioObjectID);
                    if (n > 3) n = 3;
                    memcpy(outData, objs, n * sizeof(AudioObjectID));
                    *outDataSize = n * sizeof(AudioObjectID);
                    return kAudioHardwareNoError;
                }
                case kAudioObjectPropertyControlList: {
                    if (inAddress->mScope == kAudioObjectPropertyScopeInput) {
                        *outDataSize = 0;
                        return kAudioHardwareNoError;
                    }
                    AudioObjectID ctrls[2] = { kObjectID_Volume_Output, kObjectID_Mute_Output };
                    UInt32 n = inDataSize / sizeof(AudioObjectID);
                    if (n > 2) n = 2;
                    memcpy(outData, ctrls, n * sizeof(AudioObjectID));
                    *outDataSize = n * sizeof(AudioObjectID);
                    return kAudioHardwareNoError;
                }
                case kAudioDevicePropertyNominalSampleRate:
                    if (inDataSize < sizeof(Float64)) return kAudioHardwareBadPropertySizeError;
                    pthread_mutex_lock(&gStateMutex);
                    *((Float64*)outData) = gSampleRate;
                    pthread_mutex_unlock(&gStateMutex);
                    *outDataSize = sizeof(Float64);
                    return kAudioHardwareNoError;
                case kAudioDevicePropertyAvailableNominalSampleRates: {
                    UInt32 maxItems = inDataSize / sizeof(AudioValueRange);
                    UInt32 count = (UInt32)kNumSupportedRates;
                    if (count > maxItems) count = maxItems;
                    AudioValueRange* ranges = (AudioValueRange*)outData;
                    for (UInt32 i = 0; i < count; i++) {
                        ranges[i].mMinimum = kSupportedRates[i];
                        ranges[i].mMaximum = kSupportedRates[i];
                    }
                    *outDataSize = count * sizeof(AudioValueRange);
                    return kAudioHardwareNoError;
                }
                case kAudioDevicePropertyPreferredChannelsForStereo: {
                    if (inDataSize < 2 * sizeof(UInt32)) return kAudioHardwareBadPropertySizeError;
                    UInt32* ch = (UInt32*)outData;
                    ch[0] = 1;
                    ch[1] = 2;
                    *outDataSize = 2 * sizeof(UInt32);
                    return kAudioHardwareNoError;
                }
                case kAudioDevicePropertyPreferredChannelLayout: {
                    UInt32 need = offsetof(AudioChannelLayout, mChannelDescriptions) + 2 * sizeof(AudioChannelDescription);
                    if (inDataSize < need) return kAudioHardwareBadPropertySizeError;
                    AudioChannelLayout* acl = (AudioChannelLayout*)outData;
                    memset(acl, 0, need);
                    acl->mChannelLayoutTag = kAudioChannelLayoutTag_UseChannelDescriptions;
                    acl->mNumberChannelDescriptions = 2;
                    acl->mChannelDescriptions[0].mChannelLabel = kAudioChannelLabel_Left;
                    acl->mChannelDescriptions[1].mChannelLabel = kAudioChannelLabel_Right;
                    *outDataSize = need;
                    return kAudioHardwareNoError;
                }
                default:
                    return kAudioHardwareUnknownPropertyError;
            }

        case kObjectID_Stream_Output:
            switch (inAddress->mSelector) {
                case kAudioObjectPropertyBaseClass:
                    if (inDataSize < sizeof(AudioClassID)) return kAudioHardwareBadPropertySizeError;
                    *((AudioClassID*)outData) = kAudioObjectClassID;
                    *outDataSize = sizeof(AudioClassID);
                    return kAudioHardwareNoError;
                case kAudioObjectPropertyClass:
                    if (inDataSize < sizeof(AudioClassID)) return kAudioHardwareBadPropertySizeError;
                    *((AudioClassID*)outData) = kAudioStreamClassID;
                    *outDataSize = sizeof(AudioClassID);
                    return kAudioHardwareNoError;
                case kAudioObjectPropertyOwner:
                    if (inDataSize < sizeof(AudioObjectID)) return kAudioHardwareBadPropertySizeError;
                    *((AudioObjectID*)outData) = kObjectID_Device;
                    *outDataSize = sizeof(AudioObjectID);
                    return kAudioHardwareNoError;
                case kAudioStreamPropertyIsActive:
                    if (inDataSize < sizeof(UInt32)) return kAudioHardwareBadPropertySizeError;
                    *((UInt32*)outData) = 1;
                    *outDataSize = sizeof(UInt32);
                    return kAudioHardwareNoError;
                case kAudioStreamPropertyDirection:
                    if (inDataSize < sizeof(UInt32)) return kAudioHardwareBadPropertySizeError;
                    *((UInt32*)outData) = 0; /* Output */
                    *outDataSize = sizeof(UInt32);
                    return kAudioHardwareNoError;
                case kAudioStreamPropertyTerminalType:
                    if (inDataSize < sizeof(UInt32)) return kAudioHardwareBadPropertySizeError;
                    *((UInt32*)outData) = kAudioStreamTerminalTypeSpeaker;
                    *outDataSize = sizeof(UInt32);
                    return kAudioHardwareNoError;
                case kAudioStreamPropertyStartingChannel:
                    if (inDataSize < sizeof(UInt32)) return kAudioHardwareBadPropertySizeError;
                    *((UInt32*)outData) = 1;
                    *outDataSize = sizeof(UInt32);
                    return kAudioHardwareNoError;
                case kAudioStreamPropertyLatency:
                    if (inDataSize < sizeof(UInt32)) return kAudioHardwareBadPropertySizeError;
                    *((UInt32*)outData) = 0;
                    *outDataSize = sizeof(UInt32);
                    return kAudioHardwareNoError;
                case kAudioStreamPropertyVirtualFormat:
                case kAudioStreamPropertyPhysicalFormat:
                    if (inDataSize < sizeof(AudioStreamBasicDescription)) return kAudioHardwareBadPropertySizeError;
                    pthread_mutex_lock(&gStateMutex);
                    fill_asbd((AudioStreamBasicDescription*)outData, gSampleRate);
                    pthread_mutex_unlock(&gStateMutex);
                    *outDataSize = sizeof(AudioStreamBasicDescription);
                    return kAudioHardwareNoError;
                case kAudioStreamPropertyAvailableVirtualFormats:
                case kAudioStreamPropertyAvailablePhysicalFormats: {
                    UInt32 maxItems = inDataSize / sizeof(AudioStreamRangedDescription);
                    UInt32 count = (UInt32)kNumSupportedRates;
                    if (count > maxItems) count = maxItems;
                    AudioStreamRangedDescription* descs = (AudioStreamRangedDescription*)outData;
                    for (UInt32 i = 0; i < count; i++) {
                        fill_asbd(&descs[i].mFormat, kSupportedRates[i]);
                        descs[i].mSampleRateRange.mMinimum = kSupportedRates[i];
                        descs[i].mSampleRateRange.mMaximum = kSupportedRates[i];
                    }
                    *outDataSize = count * sizeof(AudioStreamRangedDescription);
                    return kAudioHardwareNoError;
                }
                default:
                    return kAudioHardwareUnknownPropertyError;
            }

        case kObjectID_Volume_Output:
            switch (inAddress->mSelector) {
                case kAudioObjectPropertyBaseClass:
                    if (inDataSize < sizeof(AudioClassID)) return kAudioHardwareBadPropertySizeError;
                    *((AudioClassID*)outData) = kAudioLevelControlClassID;
                    *outDataSize = sizeof(AudioClassID);
                    return kAudioHardwareNoError;
                case kAudioObjectPropertyClass:
                    if (inDataSize < sizeof(AudioClassID)) return kAudioHardwareBadPropertySizeError;
                    *((AudioClassID*)outData) = kAudioVolumeControlClassID;
                    *outDataSize = sizeof(AudioClassID);
                    return kAudioHardwareNoError;
                case kAudioObjectPropertyOwner:
                    if (inDataSize < sizeof(AudioObjectID)) return kAudioHardwareBadPropertySizeError;
                    *((AudioObjectID*)outData) = kObjectID_Device;
                    *outDataSize = sizeof(AudioObjectID);
                    return kAudioHardwareNoError;
                case kAudioControlPropertyScope:
                    if (inDataSize < sizeof(AudioObjectPropertyScope)) return kAudioHardwareBadPropertySizeError;
                    *((AudioObjectPropertyScope*)outData) = kAudioObjectPropertyScopeOutput;
                    *outDataSize = sizeof(AudioObjectPropertyScope);
                    return kAudioHardwareNoError;
                case kAudioControlPropertyElement:
                    if (inDataSize < sizeof(AudioObjectPropertyElement)) return kAudioHardwareBadPropertySizeError;
                    *((AudioObjectPropertyElement*)outData) = kAudioObjectPropertyElementMain;
                    *outDataSize = sizeof(AudioObjectPropertyElement);
                    return kAudioHardwareNoError;
                case kAudioLevelControlPropertyScalarValue:
                    if (inDataSize < sizeof(Float32)) return kAudioHardwareBadPropertySizeError;
                    pthread_mutex_lock(&gStateMutex);
                    *((Float32*)outData) = gVolumeScalar;
                    pthread_mutex_unlock(&gStateMutex);
                    *outDataSize = sizeof(Float32);
                    return kAudioHardwareNoError;
                case kAudioLevelControlPropertyDecibelValue:
                    if (inDataSize < sizeof(Float32)) return kAudioHardwareBadPropertySizeError;
                    pthread_mutex_lock(&gStateMutex);
                    *((Float32*)outData) = scalar_to_db(gVolumeScalar);
                    pthread_mutex_unlock(&gStateMutex);
                    *outDataSize = sizeof(Float32);
                    return kAudioHardwareNoError;
                case kAudioLevelControlPropertyDecibelRange: {
                    if (inDataSize < sizeof(AudioValueRange)) return kAudioHardwareBadPropertySizeError;
                    AudioValueRange* r = (AudioValueRange*)outData;
                    r->mMinimum = kVolume_MinDB;
                    r->mMaximum = kVolume_MaxDB;
                    *outDataSize = sizeof(AudioValueRange);
                    return kAudioHardwareNoError;
                }
                case kAudioLevelControlPropertyConvertScalarToDecibels: {
                    if (inDataSize < sizeof(Float32)) return kAudioHardwareBadPropertySizeError;
                    Float32 s = *((Float32*)outData);
                    *((Float32*)outData) = scalar_to_db(s);
                    *outDataSize = sizeof(Float32);
                    return kAudioHardwareNoError;
                }
                case kAudioLevelControlPropertyConvertDecibelsToScalar: {
                    if (inDataSize < sizeof(Float32)) return kAudioHardwareBadPropertySizeError;
                    Float32 db = *((Float32*)outData);
                    *((Float32*)outData) = db_to_scalar(db);
                    *outDataSize = sizeof(Float32);
                    return kAudioHardwareNoError;
                }
                default:
                    return kAudioHardwareUnknownPropertyError;
            }

        case kObjectID_Mute_Output:
            switch (inAddress->mSelector) {
                case kAudioObjectPropertyBaseClass:
                    if (inDataSize < sizeof(AudioClassID)) return kAudioHardwareBadPropertySizeError;
                    *((AudioClassID*)outData) = kAudioBooleanControlClassID;
                    *outDataSize = sizeof(AudioClassID);
                    return kAudioHardwareNoError;
                case kAudioObjectPropertyClass:
                    if (inDataSize < sizeof(AudioClassID)) return kAudioHardwareBadPropertySizeError;
                    *((AudioClassID*)outData) = kAudioMuteControlClassID;
                    *outDataSize = sizeof(AudioClassID);
                    return kAudioHardwareNoError;
                case kAudioObjectPropertyOwner:
                    if (inDataSize < sizeof(AudioObjectID)) return kAudioHardwareBadPropertySizeError;
                    *((AudioObjectID*)outData) = kObjectID_Device;
                    *outDataSize = sizeof(AudioObjectID);
                    return kAudioHardwareNoError;
                case kAudioControlPropertyScope:
                    if (inDataSize < sizeof(AudioObjectPropertyScope)) return kAudioHardwareBadPropertySizeError;
                    *((AudioObjectPropertyScope*)outData) = kAudioObjectPropertyScopeOutput;
                    *outDataSize = sizeof(AudioObjectPropertyScope);
                    return kAudioHardwareNoError;
                case kAudioControlPropertyElement:
                    if (inDataSize < sizeof(AudioObjectPropertyElement)) return kAudioHardwareBadPropertySizeError;
                    *((AudioObjectPropertyElement*)outData) = kAudioObjectPropertyElementMain;
                    *outDataSize = sizeof(AudioObjectPropertyElement);
                    return kAudioHardwareNoError;
                case kAudioBooleanControlPropertyValue:
                    if (inDataSize < sizeof(UInt32)) return kAudioHardwareBadPropertySizeError;
                    pthread_mutex_lock(&gStateMutex);
                    *((UInt32*)outData) = gMuteValue;
                    pthread_mutex_unlock(&gStateMutex);
                    *outDataSize = sizeof(UInt32);
                    return kAudioHardwareNoError;
                default:
                    return kAudioHardwareUnknownPropertyError;
            }

        default:
            return kAudioHardwareBadObjectError;
    }
}

static OSStatus Driver_SetPropertyData(AudioServerPlugInDriverRef inDriver, AudioObjectID inObjectID, pid_t inClientProcessID, const AudioObjectPropertyAddress* inAddress, UInt32 inQualifierDataSize, const void* inQualifierData, UInt32 inDataSize, const void* inData) {
    (void)inClientProcessID; (void)inQualifierDataSize; (void)inQualifierData;
    if (inAddress == NULL || inData == NULL) return kAudioHardwareIllegalOperationError;

    switch (inObjectID) {
        case kObjectID_Device:
            if (inAddress->mSelector == kAudioDevicePropertyNominalSampleRate && inDataSize >= sizeof(Float64)) {
                Float64 reqRate = *((const Float64*)inData);
                Boolean valid = false;
                for (size_t i = 0; i < kNumSupportedRates; i++) {
                    if (fabs(kSupportedRates[i] - reqRate) < 1.0) {
                        valid = true;
                        reqRate = kSupportedRates[i];
                        break;
                    }
                }
                if (!valid) return kAudioDeviceUnsupportedFormatError;
                if (gHost != NULL && gHost->RequestDeviceConfigurationChange != NULL) {
                    return gHost->RequestDeviceConfigurationChange(gHost, kObjectID_Device, (UInt64)llround(reqRate), NULL);
                }
                return kAudioHardwareNoError;
            }
            return kAudioHardwareUnknownPropertyError;

        case kObjectID_Stream_Output:
            if ((inAddress->mSelector == kAudioStreamPropertyVirtualFormat ||
                 inAddress->mSelector == kAudioStreamPropertyPhysicalFormat) &&
                inDataSize >= sizeof(AudioStreamBasicDescription)) {
                const AudioStreamBasicDescription* fmt = (const AudioStreamBasicDescription*)inData;
                if (fmt->mFormatID != kAudioFormatLinearPCM || fmt->mChannelsPerFrame != 2) {
                    return kAudioDeviceUnsupportedFormatError;
                }
                pthread_mutex_lock(&gStateMutex);
                Float64 currentRate = gSampleRate;
                pthread_mutex_unlock(&gStateMutex);
                if (fabs(fmt->mSampleRate - currentRate) >= 1.0) {
                    AudioObjectPropertyAddress rateAddr = {
                        kAudioDevicePropertyNominalSampleRate,
                        kAudioObjectPropertyScopeGlobal,
                        kAudioObjectPropertyElementMain
                    };
                    return Driver_SetPropertyData(inDriver, kObjectID_Device, inClientProcessID, &rateAddr, 0, NULL, sizeof(Float64), &fmt->mSampleRate);
                }
                return kAudioHardwareNoError;
            }
            return kAudioHardwareUnknownPropertyError;

        case kObjectID_Volume_Output:
            if (inAddress->mSelector == kAudioLevelControlPropertyScalarValue && inDataSize >= sizeof(Float32)) {
                Float32 val = *((const Float32*)inData);
                if (val < 0.0f) val = 0.0f;
                if (val > 1.0f) val = 1.0f;
                pthread_mutex_lock(&gStateMutex);
                gVolumeScalar = val;
                if (gRing != NULL) {
                    atomic_store_explicit(&gRing->volumeMilli, (uint32_t)(val * 1000.0f), memory_order_release);
                }
                pthread_mutex_unlock(&gStateMutex);
                notify_property_changed(kObjectID_Volume_Output, kAudioLevelControlPropertyScalarValue, kAudioObjectPropertyScopeOutput, kAudioObjectPropertyElementMain);
                notify_property_changed(kObjectID_Volume_Output, kAudioLevelControlPropertyDecibelValue, kAudioObjectPropertyScopeOutput, kAudioObjectPropertyElementMain);
                return kAudioHardwareNoError;
            } else if (inAddress->mSelector == kAudioLevelControlPropertyDecibelValue && inDataSize >= sizeof(Float32)) {
                Float32 db = *((const Float32*)inData);
                Float32 val = db_to_scalar(db);
                pthread_mutex_lock(&gStateMutex);
                gVolumeScalar = val;
                if (gRing != NULL) {
                    atomic_store_explicit(&gRing->volumeMilli, (uint32_t)(val * 1000.0f), memory_order_release);
                }
                pthread_mutex_unlock(&gStateMutex);
                notify_property_changed(kObjectID_Volume_Output, kAudioLevelControlPropertyScalarValue, kAudioObjectPropertyScopeOutput, kAudioObjectPropertyElementMain);
                notify_property_changed(kObjectID_Volume_Output, kAudioLevelControlPropertyDecibelValue, kAudioObjectPropertyScopeOutput, kAudioObjectPropertyElementMain);
                return kAudioHardwareNoError;
            }
            return kAudioHardwareUnknownPropertyError;

        case kObjectID_Mute_Output:
            if (inAddress->mSelector == kAudioBooleanControlPropertyValue && inDataSize >= sizeof(UInt32)) {
                UInt32 m = (*((const UInt32*)inData)) ? 1 : 0;
                pthread_mutex_lock(&gStateMutex);
                gMuteValue = m;
                if (gRing != NULL) {
                    atomic_store_explicit(&gRing->isMuted, m, memory_order_release);
                }
                pthread_mutex_unlock(&gStateMutex);
                notify_property_changed(kObjectID_Mute_Output, kAudioBooleanControlPropertyValue, kAudioObjectPropertyScopeOutput, kAudioObjectPropertyElementMain);
                return kAudioHardwareNoError;
            }
            return kAudioHardwareUnknownPropertyError;

        default:
            return kAudioHardwareBadObjectError;
    }
}

static OSStatus Driver_StartIO(AudioServerPlugInDriverRef inDriver, AudioObjectID inDeviceObjectID, UInt32 inClientID) {
    (void)inDriver; (void)inClientID;
    if (inDeviceObjectID != kObjectID_Device) return kAudioHardwareBadObjectError;
    pthread_mutex_lock(&gStateMutex);
    if (gRing == NULL) {
        init_shared_ring();
    }
    gIOClients++;
    if (gIOClients == 1) {
        update_clock_constants(gSampleRate);
        gAnchorHostTime = mach_absolute_time();
        gAnchorSampleTime = 0.0;
        gSmoothedGain = gMuteValue ? 0.0f : scalar_to_linear(gVolumeScalar);
        atomic_store_explicit(&gIORunning, true, memory_order_release);
        if (gRing != NULL) {
            atomic_store_explicit(&gRing->sampleRateHz, (uint32_t)gSampleRate, memory_order_release);
            atomic_fetch_add_explicit(&gRing->generation, 1u, memory_order_acq_rel);
            atomic_store_explicit(&gRing->isRunning, 1u, memory_order_release);
        }
    }
    pthread_mutex_unlock(&gStateMutex);
    notify_property_changed(kObjectID_Device, kAudioDevicePropertyDeviceIsRunning, kAudioObjectPropertyScopeGlobal, kAudioObjectPropertyElementMain);
    return kAudioHardwareNoError;
}

static OSStatus Driver_StopIO(AudioServerPlugInDriverRef inDriver, AudioObjectID inDeviceObjectID, UInt32 inClientID) {
    (void)inDriver; (void)inClientID;
    if (inDeviceObjectID != kObjectID_Device) return kAudioHardwareBadObjectError;
    Boolean stopped = false;
    pthread_mutex_lock(&gStateMutex);
    if (gIOClients > 0) gIOClients--;
    if (gIOClients == 0) {
        atomic_store_explicit(&gIORunning, false, memory_order_release);
        if (gRing != NULL) {
            atomic_store_explicit(&gRing->isRunning, 0u, memory_order_release);
        }
        stopped = true;
    }
    pthread_mutex_unlock(&gStateMutex);
    if (stopped) {
        notify_property_changed(kObjectID_Device, kAudioDevicePropertyDeviceIsRunning, kAudioObjectPropertyScopeGlobal, kAudioObjectPropertyElementMain);
    }
    return kAudioHardwareNoError;
}

static OSStatus Driver_GetZeroTimeStamp(AudioServerPlugInDriverRef inDriver, AudioObjectID inDeviceObjectID, UInt32 inClientID, Float64* outSampleTime, UInt64* outHostTime, UInt64* outSeed) {
    (void)inDriver; (void)inClientID;
    if (inDeviceObjectID != kObjectID_Device) return kAudioHardwareBadObjectError;

    UInt32 periodFrames = zero_timestamp_period_frames(gSampleRate);
    UInt64 periodTicks = (UInt64)llround((Float64)periodFrames * gHostTicksPerFrame);
    if (periodTicks == 0) periodTicks = 1;

    UInt64 now = mach_absolute_time();
    if (now >= gAnchorHostTime) {
        UInt64 periods = (now - gAnchorHostTime) / periodTicks;
        *outHostTime = gAnchorHostTime + periods * periodTicks;
        *outSampleTime = gAnchorSampleTime + (Float64)(periods * periodFrames);
    } else {
        *outHostTime = gAnchorHostTime;
        *outSampleTime = gAnchorSampleTime;
    }
    *outSeed = 1;
    return kAudioHardwareNoError;
}

static OSStatus Driver_WillDoIOOperation(AudioServerPlugInDriverRef inDriver, AudioObjectID inDeviceObjectID, UInt32 inClientID, UInt32 inOperationID, Boolean* outWillDo, Boolean* outWillDoInPlace) {
    (void)inDriver; (void)inDeviceObjectID; (void)inClientID;
    *outWillDo = false;
    *outWillDoInPlace = true;
    if (inOperationID == kAudioServerPlugInIOOperationWriteMix) {
        *outWillDo = true;
    }
    return kAudioHardwareNoError;
}

static OSStatus Driver_BeginIOOperation(AudioServerPlugInDriverRef inDriver, AudioObjectID inDeviceObjectID, UInt32 inClientID, UInt32 inOperationID, UInt32 inIOBufferFrameSize, const AudioServerPlugInIOCycleInfo* inIOCycleInfo) {
    (void)inDriver; (void)inDeviceObjectID; (void)inClientID; (void)inOperationID; (void)inIOBufferFrameSize; (void)inIOCycleInfo;
    return kAudioHardwareNoError;
}

static OSStatus Driver_DoIOOperation(AudioServerPlugInDriverRef inDriver, AudioObjectID inDeviceObjectID, AudioObjectID inStreamObjectID, UInt32 inClientID, UInt32 inOperationID, UInt32 inIOBufferFrameSize, const AudioServerPlugInIOCycleInfo* inIOCycleInfo, void* ioMainBuffer, void* ioSecondaryBuffer) {
    (void)inDriver; (void)inClientID; (void)inIOCycleInfo; (void)ioSecondaryBuffer;
    if (inDeviceObjectID != kObjectID_Device || inStreamObjectID != kObjectID_Stream_Output) {
        return kAudioHardwareBadObjectError;
    }
    if (inOperationID != kAudioServerPlugInIOOperationWriteMix || ioMainBuffer == NULL || gRing == NULL) {
        return kAudioHardwareNoError;
    }

    float targetGain = gMuteValue ? 0.0f : scalar_to_linear(gVolumeScalar);
    float gainCoeff = 1.0f - expf(-2.0f * (float)M_PI * 80.0f / (float)fmax(1.0, gSampleRate));
    float* in = (float*)ioMainBuffer;

    uint64_t wf = atomic_load_explicit(&gRing->writeFrame, memory_order_relaxed);
    for (UInt32 i = 0; i < inIOBufferFrameSize; i++) {
        gSmoothedGain += (targetGain - gSmoothedGain) * gainCoeff;
        float g = gSmoothedGain;
        uint32_t slot = (uint32_t)((wf + i) & ZH3_RING_MASK);
        gRing->samples[slot * 2u] = in[i * 2u] * g;
        gRing->samples[slot * 2u + 1u] = in[i * 2u + 1u] * g;
    }
    atomic_store_explicit(&gRing->writeFrame, wf + (uint64_t)inIOBufferFrameSize, memory_order_release);
    return kAudioHardwareNoError;
}

static OSStatus Driver_EndIOOperation(AudioServerPlugInDriverRef inDriver, AudioObjectID inDeviceObjectID, UInt32 inClientID, UInt32 inOperationID, UInt32 inIOBufferFrameSize, const AudioServerPlugInIOCycleInfo* inIOCycleInfo) {
    (void)inDriver; (void)inDeviceObjectID; (void)inClientID; (void)inOperationID; (void)inIOBufferFrameSize; (void)inIOCycleInfo;
    return kAudioHardwareNoError;
}

static AudioServerPlugInDriverInterface gDriverInterface = {
    NULL,
    Driver_QueryInterface,
    Driver_AddRef,
    Driver_Release,
    Driver_Initialize,
    Driver_CreateDevice,
    Driver_DestroyDevice,
    Driver_AddDeviceClient,
    Driver_RemoveDeviceClient,
    Driver_PerformDeviceConfigurationChange,
    Driver_AbortDeviceConfigurationChange,
    Driver_HasProperty,
    Driver_IsPropertySettable,
    Driver_GetPropertyDataSize,
    Driver_GetPropertyData,
    Driver_SetPropertyData,
    Driver_StartIO,
    Driver_StopIO,
    Driver_GetZeroTimeStamp,
    Driver_WillDoIOOperation,
    Driver_BeginIOOperation,
    Driver_DoIOOperation,
    Driver_EndIOOperation
};

static AudioServerPlugInDriverInterface* gDriverInterfacePtr = &gDriverInterface;

__attribute__((visibility("default")))
void* ZH3Audio_Create(CFAllocatorRef allocator, CFUUIDRef requestedTypeUUID) {
    (void)allocator;
    if (requestedTypeUUID == NULL || !CFEqual(requestedTypeUUID, kAudioServerPlugInTypeUUID)) {
        return NULL;
    }
    pthread_mutex_lock(&gStateMutex);
    gRefCount++;
    pthread_mutex_unlock(&gStateMutex);
    return &gDriverInterfacePtr;
}
