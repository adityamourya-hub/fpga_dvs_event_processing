/* Firmware for the SERV RV32I core in rtl/soc/dvs_soc.v.
 *
 * Configures the noise filter and the spiking network from app.h (exported with the weights),
 * then handles every SNN time step: read scores -> argmax -> debounce -> LEDs + UART packet.
 *
 * Result packet, 8 + 2*N_CLASSES bytes, one per 8.192 ms step:
 *   A5 | step | winner | decision | events_hi events_lo | hidden_spikes | scores (int16, big endian) | xor
 */
#include <stdint.h>
#include "app.h"

#define REG(o)      (*(volatile uint32_t *)(0x40000000u + (o)))
#define STATUS      REG(0x00)
#define CTRL        REG(0x04)
#define DT          REG(0x08)
#define SNN_CFG     REG(0x0C)
#define VTH         REG(0x10)
#define TX          REG(0x14)
#define LED         REG(0x18)
#define INFO        REG(0x1C)
#define SCORE(i)    (((volatile int32_t *)0x40000020u)[i])

#define ST_RESULT   1u
#define ST_MAP      2u
#define ST_TX       4u
#define IDLE_CLASS  0xFFu

static uint8_t checksum;

static void put(uint8_t b)
{
    while (!(STATUS & ST_TX)) ;
    TX = b;
    checksum ^= b;
}

int main(void)
{
    uint8_t step = 0, pending = IDLE_CLASS, decision = IDLE_CLASS, held = 0;
    int32_t score[APP_N_CLASSES];

    DT      = APP_DT_US;
    VTH     = APP_VTH;
    SNN_CFG = APP_BIN_THR | APP_KU1 << 4 | APP_KV1 << 7 | APP_KU2 << 10 | APP_KV2 << 13;
    while (!(STATUS & ST_MAP)) ;                    /* timestamp map cleared */
    CTRL = 1u | APP_FILTER_EN << 1 | APP_SRC_AER << 2;
    LED = 0x80;                                     /* ready */

    for (;;) {
        while (!(STATUS & ST_RESULT)) ;
        uint32_t info = INFO;
        uint8_t winner = 0;
        for (int i = 0; i < APP_N_CLASSES; i++) {
            score[i] = SCORE(i);
            if (score[i] > score[winner]) winner = i;
        }
        STATUS = 0;                                 /* release the SNN for the next step */

        /* debounce: a new class must win APP_HOLD steps in a row; too few events means idle */
        uint8_t cand = (info >> 16) < APP_MIN_EVENTS ? IDLE_CLASS : winner;
        if (cand != pending) { pending = cand; held = 0; }
        if (held < APP_HOLD) held++;
        if (held == APP_HOLD) decision = pending;
        LED = decision == IDLE_CLASS ? 0x80 : 0x80 | 1u << decision;

        checksum = 0;
        put(0xA5); put(step++); put(winner); put(decision);
        put(info >> 24); put(info >> 16); put(info >> 8);
        for (int i = 0; i < APP_N_CLASSES; i++) { put(score[i] >> 8); put(score[i]); }
        put(checksum);
    }
}
