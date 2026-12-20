/* Host verification only: call the exact exponential exported by pinned PyTorch. */
#include <immintrin.h>
extern __m512 Sleef_expf16_u10(__m512);
void probe_exp(const float *input, float *output, int count) {
    for (int i = 0; i < count; i += 16) {
        unsigned mask = count-i >= 16 ? 65535u : (1u << (count-i))-1u;
        _mm512_mask_storeu_ps(output+i, mask,
            Sleef_expf16_u10(_mm512_maskz_loadu_ps(mask, input+i)));
    }
}
