/* Fast background-activity filter: same decisions as host/ba_filter_model.py (tested),
 * used only to push millions of training events through the filter in seconds. */
#include <stdint.h>
#include <string.h>
void ba_filter(int n, const uint8_t *x, const uint8_t *y, const int64_t *t, int dt, uint8_t *pass)
{
    static uint16_t ts[128][128];
    static uint8_t valid[128][128];
    memset(valid, 0, sizeof valid);
    for (int i = 0; i < n; i++) {
        uint16_t now = (uint16_t)t[i];
        pass[i] = valid[y[i]][x[i]] && (uint16_t)(now - ts[y[i]][x[i]]) < dt;
        for (int dy = -1; dy <= 1; dy++)
            for (int dx = -1; dx <= 1; dx++) {
                int a = x[i] + dx, b = y[i] + dy;
                if ((dx || dy) && a >= 0 && a < 128 && b >= 0 && b < 128) { ts[b][a] = now; valid[b][a] = 1; }
            }
    }
}
