// Pier spike: USB port-reset of one device by VID:PID (forces macOS to re-enumerate and re-probe it). Needs root for storage devices.
#include <stdio.h>
#include <stdlib.h>
#include <libusb-1.0/libusb.h>
int main(int c,char**v){ if(c<3){puts("usage: pier-usb-reset VID PID (hex)");return 2;}
 libusb_context*x; libusb_init(&x); libusb_device_handle*h=libusb_open_device_with_vid_pid(x,strtol(v[1],0,16),strtol(v[2],0,16));
 if(!h){puts("open failed");return 1;} libusb_set_auto_detach_kernel_driver(h,1);
 int r=libusb_reset_device(h); printf("reset: %s\n",r?libusb_error_name(r):"ok"); libusb_close(h); libusb_exit(x); return r?1:0;}
