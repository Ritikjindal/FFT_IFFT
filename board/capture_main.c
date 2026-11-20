/* ZedBoard bare-metal application. BSP stdout must be ps7_uart_1, 115200 8N1. */
#include "xil_io.h"
#include "xil_printf.h"
#include "xparameters.h"

#define GPIO_BASE XPAR_XGPIO_0_BASEADDR
#define CONTROL_WIDTH XPAR_XGPIO_0_GPIO_WIDTH
#if CONTROL_WIDTH < 7 || CONTROL_WIDTH > 13
#error Unsupported capture GPIO width
#endif
#define CONTROL   (GPIO_BASE + 0x00U)
#define STATUS    (GPIO_BASE + 0x08U)
#define READY     (1U << 17)
#define PASS      (1U << 18)
#define ASAP      (1U << 19)
#define COMPLETE  (1U << 20)
/* Control bits are {ack, stream, pair address, 2-bit component}. */
#define STREAM_BIT (CONTROL_WIDTH - 2U)
#define STREAM_FIELDS (1U << STREAM_BIT)
#define ACK        (1U << (CONTROL_WIDTH - 1U))

static void send_stream(unsigned inverse)
{
    static const char hex[] = "0123456789abcdef";
    xil_printf("%s\r\n", inverse ? "IFFT" : "FFT");
    for (unsigned i = 0; i < STREAM_FIELDS; ++i) {
        Xil_Out32(CONTROL, (inverse << STREAM_BIT) | i);
        unsigned value = Xil_In32(STATUS) & (inverse ? 0xffffU : 0x1ffffU);
        for (int shift = inverse ? 12 : 16; shift >= 0; shift -= 4)
            xil_printf("%c", hex[(value >> shift) & 15U]);
        xil_printf("%s", (i % 4 == 3) ? "\r\n" : " ");
    }
}

int main(void)
{
    Xil_Out32(CONTROL, 0);
    for (;;) {
        unsigned status;
        do { status = Xil_In32(STATUS); } while (!(status & READY));
        xil_printf("BEGIN %s %s\r\n", (status & ASAP) ? "ASAP" : "NAIVE",
                   (status & PASS) ? "PASS" : "FAIL");
        if (status & COMPLETE) {
            send_stream(0);
            send_stream(1);
        } else {
            xil_printf("ERROR incomplete frame\r\n");
        }
        xil_printf("END\r\n");
        Xil_Out32(CONTROL, ACK);
        while (Xil_In32(STATUS) & READY) {}
        Xil_Out32(CONTROL, 0);
    }
}
