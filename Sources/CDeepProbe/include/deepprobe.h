#ifndef DEEPPROBE_H
#define DEEPPROBE_H
#include <stdint.h>
typedef struct {
    int      attempted;        // 1 if a probe was tried
    int      error;            // 0 ok; 1 device not found; 2 open failed; 3 claim failed (needs root); 4 transport error
    char     error_text[96];
    int      test_unit_ready;  // CSW status of TEST UNIT READY (0 = ready)
    char     vendor[9];
    char     product[17];
    char     revision[5];
    int      removable;
    uint64_t capacity_bytes;   // 0 if READ CAPACITY failed
    uint32_t block_size;
    int      sense_key, asc, ascq; // from REQUEST SENSE after the commands
    int      mbr_signature_ok; // 0x55AA at LBA0
    int      mbr_partition_type; // type of first MBR partition, 0 if none
    int      gpt_present;
    int      write_protected;  // MODE SENSE(6) WP bit, -1 unknown
} pier_deep_result;
// Read-only SCSI probe (TEST UNIT READY, INQUIRY, REQUEST SENSE, READ CAPACITY, READ(10) LBA0-1, MODE SENSE).
// Needs root on macOS (it detaches the kernel driver from the interface for the duration).
void pier_deep_probe(uint16_t vid, uint16_t pid, pier_deep_result *out);
#endif
