#include "deepprobe.h"
#include <string.h>
#include <stdio.h>
#include <libusb-1.0/libusb.h>

static int bot(libusb_device_handle *h, uint8_t out, uint8_t in, uint8_t *cdb, int cl, uint8_t *buf, int dl, int *got) {
    static uint32_t tag = 1;
    uint8_t cbw[31] = {0x55, 0x53, 0x42, 0x43};
    memcpy(cbw + 4, &tag, 4); tag++;
    cbw[8] = dl & 255; cbw[9] = (dl >> 8) & 255; cbw[12] = dl ? 0x80 : 0; cbw[14] = (uint8_t)cl;
    memcpy(cbw + 15, cdb, cl);
    int x = 0, r = libusb_bulk_transfer(h, out, cbw, 31, &x, 4000);
    if (r) return -1;
    int g = 0;
    if (dl) {
        r = libusb_bulk_transfer(h, in, buf, dl, &g, 4000);
        if (r == LIBUSB_ERROR_PIPE) libusb_clear_halt(h, in);
        else if (r) return -1;
    }
    uint8_t csw[13] = {0};
    r = libusb_bulk_transfer(h, in, csw, 13, &x, 4000);
    if (r == LIBUSB_ERROR_PIPE) { libusb_clear_halt(h, in); r = libusb_bulk_transfer(h, in, csw, 13, &x, 4000); }
    if (r) return -1;
    if (got) *got = g;
    return csw[12];
}

static void seterr(pier_deep_result *o, int code, const char *t) { o->error = code; snprintf(o->error_text, sizeof o->error_text, "%s", t); }

void pier_deep_probe(uint16_t vid, uint16_t pid, pier_deep_result *o) {
    memset(o, 0, sizeof *o);
    o->attempted = 1; o->write_protected = -1; o->test_unit_ready = -1;
    libusb_context *c = NULL;
    if (libusb_init(&c)) { seterr(o, 4, "libusb init failed"); return; }
    libusb_device_handle *h = libusb_open_device_with_vid_pid(c, vid, pid);
    if (!h) { seterr(o, 1, "device not found or cannot be opened"); libusb_exit(c); return; }
    libusb_set_auto_detach_kernel_driver(h, 1);
    libusb_detach_kernel_driver(h, 0);
    if (libusb_claim_interface(h, 0)) { seterr(o, 3, "cannot claim the interface (needs administrator rights)"); libusb_close(h); libusb_exit(c); return; }
    uint8_t ep_out = 0, ep_in = 0;
    libusb_device *d = libusb_get_device(h);
    struct libusb_config_descriptor *cfg = NULL;
    if (!libusb_get_active_config_descriptor(d, &cfg)) {
        const struct libusb_interface_descriptor *a = &cfg->interface[0].altsetting[0];
        for (int e = 0; e < a->bNumEndpoints; e++) { uint8_t ad = a->endpoint[e].bEndpointAddress; if (ad & 0x80) ep_in = ad; else ep_out = ad; }
        libusb_free_config_descriptor(cfg);
    }
    if (!ep_in || !ep_out) { seterr(o, 4, "no bulk endpoints"); goto done; }
    uint8_t tur[6] = {0}, inq[6] = {0x12, 0, 0, 0, 36, 0}, rs[6] = {0x03, 0, 0, 0, 18, 0}, rc[10] = {0x25}, ms[6] = {0x1A, 0, 0x3F, 0, 192, 0};
    uint8_t b[512] = {0};
    int g;
    o->test_unit_ready = bot(h, ep_out, ep_in, tur, 6, NULL, 0, NULL);
    if (o->test_unit_ready < 0) { seterr(o, 4, "transport error on TEST UNIT READY"); goto done; }
    if (bot(h, ep_out, ep_in, inq, 6, b, 36, &g) == 0 && g >= 36) {
        memcpy(o->vendor, b + 8, 8); memcpy(o->product, b + 16, 16); memcpy(o->revision, b + 32, 4);
        o->removable = b[1] >> 7;
        for (int i = 7; i >= 0 && o->vendor[i] == ' '; i--) o->vendor[i] = 0;
        for (int i = 15; i >= 0 && o->product[i] == ' '; i--) o->product[i] = 0;
    }
    memset(b, 0, sizeof b);
    if (bot(h, ep_out, ep_in, rc, 10, b, 8, &g) == 0 && g >= 8) {
        uint32_t last = (b[0] << 24) | (b[1] << 16) | (b[2] << 8) | b[3];
        o->block_size = (b[4] << 24) | (b[5] << 16) | (b[6] << 8) | b[7];
        o->capacity_bytes = ((uint64_t)last + 1) * o->block_size;
        uint8_t rd[10] = {0x28, 0, 0, 0, 0, 0, 0, 0, 2, 0};
        uint8_t sec[1024] = {0};
        if (o->block_size == 512 && bot(h, ep_out, ep_in, rd, 10, sec, 1024, &g) == 0 && g >= 1024) {
            o->mbr_signature_ok = (sec[510] == 0x55 && sec[511] == 0xAA);
            o->mbr_partition_type = sec[446 + 4];
            o->gpt_present = (memcmp(sec + 512, "EFI PART", 8) == 0);
        }
    }
    memset(b, 0, sizeof b);
    if (bot(h, ep_out, ep_in, ms, 6, b, 192, &g) == 0 && g >= 4) o->write_protected = (b[2] & 0x80) ? 1 : 0;
    memset(b, 0, sizeof b);
    if (bot(h, ep_out, ep_in, rs, 6, b, 18, &g) == 0 && g >= 14) { o->sense_key = b[2] & 0xF; o->asc = b[12]; o->ascq = b[13]; }
done:
    libusb_release_interface(h, 0);
    libusb_close(h);
    libusb_exit(c);
}
