#ifndef LOOM_ATOMIC_H
#define LOOM_ATOMIC_H

#include <stdint.h>

static inline __attribute__((always_inline)) uint64_t loom_atomic_load_relaxed(const uint64_t *p) {
    return __atomic_load_n(p, __ATOMIC_RELAXED);
}

static inline __attribute__((always_inline)) void loom_atomic_store_relaxed(uint64_t *p, uint64_t v) {
    __atomic_store_n(p, v, __ATOMIC_RELAXED);
}

#endif
