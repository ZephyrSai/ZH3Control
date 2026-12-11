#ifndef ZH3_SHARED_RING_H
#define ZH3_SHARED_RING_H

#include <stdint.h>
#include <stdbool.h>
#include <stdatomic.h>

#ifdef __cplusplus
extern "C" {
#endif

#define ZH3_SHM_NAME "/zh3_audio_ring_v2"
#define ZH3_RING_MAGIC 0x5A483352u
#define ZH3_RING_VERSION 1u
#define ZH3_RING_FRAMES 131072u
#define ZH3_RING_MASK (ZH3_RING_FRAMES - 1u)

typedef struct ZH3SharedRing {
    uint32_t magic;
    uint32_t version;
    _Atomic uint64_t writeFrame;
    _Atomic uint32_t sampleRateHz;
    _Atomic uint32_t isRunning;
    _Atomic uint32_t generation;
    _Atomic uint32_t volumeMilli;
    _Atomic uint32_t isMuted;
    uint32_t reserved[8];
    float samples[ZH3_RING_FRAMES * 2u];
} ZH3SharedRing;

typedef struct ZH3RingReader {
    double readPos;
    uint32_t lastGeneration;
    uint8_t active;
    uint32_t fadeInRemaining;
} ZH3RingReader;

const ZH3SharedRing* _Nullable zh3_shm_open_readonly(void);
void zh3_shm_close_readonly(const ZH3SharedRing* _Nullable ring);

void zh3_ring_reader_reset(ZH3RingReader* _Nonnull reader);
bool zh3_ring_read_stereo(
    const ZH3SharedRing* _Nullable ring,
    ZH3RingReader* _Nonnull reader,
    float* _Nonnull outInterleaved,
    uint32_t frameCount,
    double outputSampleRate
);

uint32_t zh3_shm_is_running(const ZH3SharedRing* _Nullable ring);
uint32_t zh3_shm_sample_rate(const ZH3SharedRing* _Nullable ring);

void zh3_ring_init_for_test(ZH3SharedRing* _Nonnull ring, uint32_t sampleRateHz);
void zh3_ring_set_running_for_test(ZH3SharedRing* _Nonnull ring, uint32_t running);
void zh3_ring_write_stereo_for_test(
    ZH3SharedRing* _Nonnull ring,
    const float* _Nonnull inInterleaved,
    uint32_t frameCount
);

#ifdef __cplusplus
}
#endif

#endif /* ZH3_SHARED_RING_H */
