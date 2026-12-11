#include "ZH3SharedRing.h"
#include <fcntl.h>
#include <math.h>
#include <string.h>
#include <sys/mman.h>
#include <sys/stat.h>
#include <unistd.h>

const ZH3SharedRing* _Nullable zh3_shm_open_readonly(void) {
    int fd = shm_open(ZH3_SHM_NAME, O_RDONLY, 0);
    if (fd < 0) {
        return NULL;
    }

    struct stat st;
    if (fstat(fd, &st) != 0 || (size_t)st.st_size < sizeof(ZH3SharedRing)) {
        close(fd);
        return NULL;
    }

    void* ptr = mmap(NULL, sizeof(ZH3SharedRing), PROT_READ, MAP_SHARED, fd, 0);
    close(fd);
    if (ptr == MAP_FAILED) {
        return NULL;
    }

    const ZH3SharedRing* ring = (const ZH3SharedRing*)ptr;
    if (ring->magic != ZH3_RING_MAGIC || ring->version != ZH3_RING_VERSION) {
        munmap(ptr, sizeof(ZH3SharedRing));
        return NULL;
    }
    return ring;
}

void zh3_shm_close_readonly(const ZH3SharedRing* _Nullable ring) {
    if (ring != NULL) {
        munmap((void*)ring, sizeof(ZH3SharedRing));
    }
}

void zh3_ring_reader_reset(ZH3RingReader* _Nonnull reader) {
    reader->readPos = 0.0;
    reader->lastGeneration = 0;
    reader->active = 0;
    reader->fadeInRemaining = 0;
}

uint32_t zh3_shm_is_running(const ZH3SharedRing* _Nullable ring) {
    if (ring == NULL) return 0;
    return atomic_load_explicit(&ring->isRunning, memory_order_acquire);
}

uint32_t zh3_shm_sample_rate(const ZH3SharedRing* _Nullable ring) {
    if (ring == NULL) return 0;
    return atomic_load_explicit(&ring->sampleRateHz, memory_order_acquire);
}

void zh3_ring_init_for_test(ZH3SharedRing* _Nonnull ring, uint32_t sampleRateHz) {
    memset(ring, 0, sizeof(*ring));
    ring->magic = ZH3_RING_MAGIC;
    ring->version = ZH3_RING_VERSION;
    atomic_store_explicit(&ring->sampleRateHz, sampleRateHz, memory_order_release);
    atomic_store_explicit(&ring->generation, 1u, memory_order_release);
    atomic_store_explicit(&ring->isRunning, 1u, memory_order_release);
}

void zh3_ring_set_running_for_test(ZH3SharedRing* _Nonnull ring, uint32_t running) {
    atomic_store_explicit(&ring->isRunning, running, memory_order_release);
}

void zh3_ring_write_stereo_for_test(
    ZH3SharedRing* _Nonnull ring,
    const float* _Nonnull inInterleaved,
    uint32_t frameCount
) {
    uint64_t wf = atomic_load_explicit(&ring->writeFrame, memory_order_relaxed);
    for (uint32_t i = 0; i < frameCount; i++) {
        uint32_t slot = (uint32_t)((wf + i) & ZH3_RING_MASK);
        ring->samples[slot * 2u] = inInterleaved[i * 2u];
        ring->samples[slot * 2u + 1u] = inInterleaved[i * 2u + 1u];
    }
    atomic_store_explicit(&ring->writeFrame, wf + frameCount, memory_order_release);
}

bool zh3_ring_read_stereo(
    const ZH3SharedRing* _Nullable ring,
    ZH3RingReader* _Nonnull reader,
    float* _Nonnull outInterleaved,
    uint32_t frameCount,
    double outputSampleRate
) {
    if (frameCount == 0) {
        return false;
    }

    if (ring == NULL) {
        memset(outInterleaved, 0, (size_t)frameCount * 2u * sizeof(float));
        reader->active = 0;
        return false;
    }

    uint32_t running = atomic_load_explicit(&ring->isRunning, memory_order_acquire);
    uint64_t writeFrame = atomic_load_explicit(&ring->writeFrame, memory_order_acquire);
    uint32_t gen = atomic_load_explicit(&ring->generation, memory_order_acquire);
    uint32_t inRateHz = atomic_load_explicit(&ring->sampleRateHz, memory_order_acquire);

    if (running == 0 || writeFrame < 2u || inRateHz == 0) {
        memset(outInterleaved, 0, (size_t)frameCount * 2u * sizeof(float));
        reader->active = 0;
        reader->lastGeneration = gen;
        return false;
    }

    double inRate = (double)inRateHz;
    double outRate = outputSampleRate > 1.0 ? outputSampleRate : inRate;
    double rateRatio = inRate / outRate;

    double targetLead = fmax(1024.0, fmin((double)ZH3_RING_FRAMES * 0.35, inRate * 0.025));

    if (!reader->active || reader->lastGeneration != gen) {
        reader->lastGeneration = gen;
        reader->readPos = ((double)writeFrame > targetLead) ? ((double)writeFrame - targetLead) : 0.0;
        reader->active = 1;
        reader->fadeInRemaining = 64u;
    }

    double avail = (double)writeFrame - reader->readPos;
    double minNeeded = (double)frameCount * rateRatio + 2.0;

    if (avail < minNeeded || avail > (double)(ZH3_RING_FRAMES - 2048u)) {
        reader->readPos = ((double)writeFrame > targetLead) ? ((double)writeFrame - targetLead) : 0.0;
        avail = (double)writeFrame - reader->readPos;
        reader->fadeInRemaining = 64u;
        if (avail < minNeeded) {
            memset(outInterleaved, 0, (size_t)frameCount * 2u * sizeof(float));
            return false;
        }
    }

    double err = avail - targetLead;
    double corr = err * 1.0e-6;
    if (corr > 0.0005) corr = 0.0005;
    if (corr < -0.0005) corr = -0.0005;
    double step = rateRatio * (1.0 + corr);

    double maxValidPos = (double)(writeFrame - 2u);
    for (uint32_t i = 0; i < frameCount; i++) {
        if (reader->readPos > maxValidPos) {
            outInterleaved[i * 2u] = 0.0f;
            outInterleaved[i * 2u + 1u] = 0.0f;
            continue;
        }
        uint64_t idx0 = (uint64_t)reader->readPos;
        double frac = reader->readPos - (double)idx0;
        uint32_t m0 = (uint32_t)(idx0 & ZH3_RING_MASK);
        uint32_t m1 = (uint32_t)((idx0 + 1u) & ZH3_RING_MASK);

        float l0 = ring->samples[m0 * 2u];
        float r0 = ring->samples[m0 * 2u + 1u];
        float l1 = ring->samples[m1 * 2u];
        float r1 = ring->samples[m1 * 2u + 1u];

        float l = (float)(l0 + (l1 - l0) * frac);
        float r = (float)(r0 + (r1 - r0) * frac);

        if (reader->fadeInRemaining > 0) {
            float gain = (float)(64u - reader->fadeInRemaining) / 64.0f;
            l *= gain;
            r *= gain;
            reader->fadeInRemaining--;
        }

        outInterleaved[i * 2u] = l;
        outInterleaved[i * 2u + 1u] = r;
        reader->readPos += step;
    }

    return true;
}
