// Pier spike: unprivileged USB-level diagnostic (descriptors, status, Bulk-Only Get Max LUN) via libusb.
// Build: clang -I/opt/homebrew/include -L/opt/homebrew/lib -lusb-1.0 -o pier-usb-diag pier-usb-diag.c
#include <stdio.h>
#include <string.h>
#include <libusb-1.0/libusb.h>

static int bot(libusb_device_handle*h,uint8_t out,uint8_t in,uint8_t*cdb,int cl,uint8_t*buf,int dl,const char*name){
  static uint32_t tag=1; uint8_t cbw[31]={0x55,0x53,0x42,0x43}; memcpy(cbw+4,&tag,4); tag++;
  cbw[8]=dl&255;cbw[9]=(dl>>8)&255; cbw[12]=dl?0x80:0; cbw[14]=cl; memcpy(cbw+15,cdb,cl);
  int x; int r=libusb_bulk_transfer(h,out,cbw,31,&x,4000); if(r){printf("  %-18s: CBW send %s\n",name,libusb_error_name(r));return -1;}
  int got=0; if(dl){r=libusb_bulk_transfer(h,in,buf,dl,&got,4000); if(r&&r!=LIBUSB_ERROR_PIPE){printf("  %-18s: data %s\n",name,libusb_error_name(r));}
    if(r==LIBUSB_ERROR_PIPE) libusb_clear_halt(h,in);}
  uint8_t csw[13]={0}; r=libusb_bulk_transfer(h,in,csw,13,&x,4000);
  if(r==LIBUSB_ERROR_PIPE){libusb_clear_halt(h,in); r=libusb_bulk_transfer(h,in,csw,13,&x,4000);}
  if(r){printf("  %-18s: CSW %s\n",name,libusb_error_name(r));return -1;}
  printf("  %-18s: CSW status=%d (0=passed,1=failed,2=phase error) data_bytes=%d\n",name,csw[12],got); return csw[12];}
int main(int argc,char**argv){
  libusb_context*c; libusb_init(&c); libusb_device**l; ssize_t n=libusb_get_device_list(c,&l);
  for(ssize_t i=0;i<n;i++){
    struct libusb_device_descriptor d; libusb_get_device_descriptor(l[i],&d);
    struct libusb_config_descriptor*cfg=NULL; if(libusb_get_active_config_descriptor(l[i],&cfg)) cfg=NULL;
    int ms=0; if(cfg) for(int k=0;k<cfg->bNumInterfaces;k++) if(cfg->interface[k].altsetting[0].bInterfaceClass==8) ms=1;
    if(!ms) continue;
    printf("USB %04x:%04x bcdUSB=%x.%02x speed=%d bus=%d port=%d addr=%d\n",d.idVendor,d.idProduct,d.bcdUSB>>8,d.bcdUSB&0xff,libusb_get_device_speed(l[i]),libusb_get_bus_number(l[i]),libusb_get_port_number(l[i]),libusb_get_device_address(l[i]));
    printf("  config: bMaxPower=%d mA, interfaces=%d\n",cfg->MaxPower*2,cfg->bNumInterfaces);
    for(int k=0;k<cfg->bNumInterfaces;k++){const struct libusb_interface_descriptor*a=&cfg->interface[k].altsetting[0];
      printf("  interface %d: class=%d subclass=%d protocol=%d (%s) endpoints=%d\n",a->bInterfaceNumber,a->bInterfaceClass,a->bInterfaceSubClass,a->bInterfaceProtocol,
        a->bInterfaceClass==8?(a->bInterfaceProtocol==0x50?"Mass Storage, Bulk-Only SCSI":a->bInterfaceProtocol==0x62?"Mass Storage, UASP":"Mass Storage, other"):"other",a->bNumEndpoints);
      for(int e=0;e<a->bNumEndpoints;e++) printf("    ep 0x%02x attrs=0x%02x maxpkt=%d\n",a->endpoint[e].bEndpointAddress,a->endpoint[e].bmAttributes,a->endpoint[e].wMaxPacketSize);}
    libusb_device_handle*h=NULL; int r=libusb_open(l[i],&h);
    printf("  open: %s\n",r?libusb_error_name(r):"ok");
    if(!r){
      unsigned char s[128]; int len;
      if(d.iManufacturer&&(len=libusb_get_string_descriptor_ascii(h,d.iManufacturer,s,127))>0)printf("  manufacturer='%s'\n",s);
      if(d.iProduct&&(len=libusb_get_string_descriptor_ascii(h,d.iProduct,s,127))>0)printf("  product='%s'\n",s);
      uint8_t st[2]={0}; r=libusb_control_transfer(h,0x80,0x00,0,0,st,2,2000); printf("  GET_STATUS(device): %s status=0x%02x%02x (bit0=self-powered, bit1=remote wakeup)\n",r==2?"ok":libusb_error_name(r),st[1],st[0]);
      uint8_t lun=0xff; r=libusb_control_transfer(h,0xA1,0xFE,0,0,&lun,1,3000); printf("  Bulk-Only GET MAX LUN: %s%s max_lun=%d\n",r==1?"ok":libusb_error_name(r),r==LIBUSB_ERROR_PIPE?" (STALL: device has a single LUN, normal)":"",r==1?lun:-1);

      libusb_set_auto_detach_kernel_driver(h,1); r=libusb_detach_kernel_driver(h,0); printf("  detach kernel driver: %s\n",r?libusb_error_name(r):"ok"); r=libusb_claim_interface(h,0); printf("  claim interface 0: %s\n",r?libusb_error_name(r):"ok");
      if(!r){ uint8_t ep_out=0,ep_in=0; for(int e=0;e<cfg->interface[0].altsetting[0].bNumEndpoints;e++){uint8_t a=cfg->interface[0].altsetting[0].endpoint[e].bEndpointAddress; if(a&0x80)ep_in=a; else ep_out=a;}
        uint8_t tur[6]={0},inq[6]={0x12,0,0,0,36,0},rs[6]={0x03,0,0,0,18,0},rc[10]={0x25},b[96]={0};
        bot(h,ep_out,ep_in,tur,6,NULL,0,"TEST UNIT READY");
        bot(h,ep_out,ep_in,inq,6,b,36,"INQUIRY"); printf("      vendor='%.8s' product='%.16s' rev='%.4s' type=0x%02x removable=%d\n",b+8,b+16,b+32,b[0]&0x1f,b[1]>>7);
        memset(b,0,sizeof b); bot(h,ep_out,ep_in,rs,6,b,18,"REQUEST SENSE"); printf("      sense key=0x%x ASC=0x%02x ASCQ=0x%02x\n",b[2]&15,b[12],b[13]);
        memset(b,0,sizeof b); int cs=bot(h,ep_out,ep_in,rc,10,b,8,"READ CAPACITY(10)");
        if(cs==0){unsigned last=(b[0]<<24)|(b[1]<<16)|(b[2]<<8)|b[3],bs=(b[4]<<24)|(b[5]<<16)|(b[6]<<8)|b[7]; printf("      last LBA=%u block=%u => %.2f GB\n",last,bs,((double)last+1)*bs/1e9);}
        if(cs==0){ uint8_t rd[10]={0x28,0,0,0,0,0,0,0,2,0}; uint8_t sec[1024]={0};
          if(bot(h,ep_out,ep_in,rd,10,sec,1024,"READ(10) LBA0-1")==0){
            printf("      LBA0 signature=%02x%02x (55aa = MBR/boot sector valid), OEM/type bytes='%.8s'\n",sec[510],sec[511],sec+3);
            for(int p=0;p<4;p++){uint8_t*e=sec+446+p*16; if(e[4]) printf("      MBR partition %d: type=0x%02x boot=0x%02x start LBA=%u sectors=%u\n",p+1,e[4],e[0],*(uint32_t*)(e+8),*(uint32_t*)(e+12));}
            printf("      LBA1 signature='%.8s' (EFI PART = GPT)\n",sec+512);}}
        else {memset(b,0,sizeof b); bot(h,ep_out,ep_in,rs,6,b,18,"REQUEST SENSE"); printf("      sense key=0x%x ASC=0x%02x ASCQ=0x%02x\n",b[2]&15,b[12],b[13]);}
        libusb_release_interface(h,0);} 
      libusb_close(h);
    }
    if(cfg)libusb_free_config_descriptor(cfg);
  }
  libusb_free_device_list(l,1); libusb_exit(c); return 0; }
