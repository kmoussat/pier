// Pier spike: low-level SCSI diagnostic for USB mass-storage devices on macOS.
// Sends TEST UNIT READY, INQUIRY, READ CAPACITY(10) through IOKit's SCSITaskUserClient and prints SCSI sense data.
// Read-only commands only. Build: clang -o pier-scsi-diag pier-scsi-diag.c -framework IOKit -framework CoreFoundation
#include <stdio.h>
#include <string.h>
#include <stdlib.h>
#include <IOKit/IOKitLib.h>
#include <IOKit/IOCFPlugIn.h>
#include <IOKit/scsi/SCSITaskLib.h>
#include <IOKit/storage/IOStorageDeviceCharacteristics.h>

static const char *status_name(SCSITaskStatus s){switch(s){case kSCSITaskStatus_GOOD:return "GOOD";case kSCSITaskStatus_CHECK_CONDITION:return "CHECK CONDITION";case kSCSITaskStatus_BUSY:return "BUSY";case kSCSITaskStatus_No_Status:return "NO STATUS";default:return "other";}}

static void run(SCSITaskDeviceInterface **dev, const char *name, uint8_t *cdb, int cdblen, void *buf, uint32_t len, int exclusive_ok){
  SCSITaskInterface **task = (*dev)->CreateSCSITask(dev);
  if(!task){printf("  %-18s: cannot create task\n",name);return;}
  SCSITaskStatus st=0; SCSI_Sense_Data sense; memset(&sense,0,sizeof sense); UInt64 xfer=0;
  SCSITaskStatus tstat; 
  (*task)->SetCommandDescriptorBlock(task,cdb,cdblen);
  SCSITaskSGElement sg={(uintptr_t)buf,len};
  if(len) (*task)->SetScatterGatherEntries(task,&sg,1,len,kSCSIDataTransfer_FromTargetToInitiator);
  else (*task)->SetScatterGatherEntries(task,&sg,0,0,kSCSIDataTransfer_NoDataTransfer);
  (*task)->SetTimeoutDuration(task,8000);
  SCSIServiceResponse resp=0;
  IOReturn r=(*task)->ExecuteTaskSync(task,&sense,&tstat,&xfer);
  (*task)->GetSCSIServiceResponse(task,&resp);
  st=tstat;
  printf("  %-18s: IOReturn=0x%08x service_response=%d status=%s transferred=%llu\n",name,r,(int)resp,status_name(st),xfer);
  if(st==kSCSITaskStatus_CHECK_CONDITION){
    printf("      sense: key=0x%x (%s) ASC=0x%02x ASCQ=0x%02x\n", sense.SENSE_KEY&0x0f,
      (const char*[]){"NO SENSE","RECOVERED","NOT READY","MEDIUM ERROR","HARDWARE ERROR","ILLEGAL REQUEST","UNIT ATTENTION","DATA PROTECT","BLANK","VENDOR","COPY ABORTED","ABORTED COMMAND","","","MISCOMPARE",""}[sense.SENSE_KEY&0x0f],
      sense.ADDITIONAL_SENSE_CODE, sense.ADDITIONAL_SENSE_CODE_QUALIFIER);
  }
  (*task)->Release(task);
}

int main(int argc,char**argv){
  io_iterator_t it; 
  if(IOServiceGetMatchingServices(kIOMainPortDefault,IOServiceMatching("IOSCSILogicalUnitNub"),&it)!=KERN_SUCCESS){puts("no SCSI service list");return 1;}
  io_service_t s; int n=0;
  while((s=IOIteratorNext(it))){
    CFTypeRef cat=IORegistryEntryCreateCFProperty(s,CFSTR("IOMatchCategory"),kCFAllocatorDefault,0);
    CFMutableDictionaryRef props=NULL; IORegistryEntryCreateCFProperties(s,&props,kCFAllocatorDefault,0);
    char vend[64]="?",prod[64]="?"; 
    CFStringRef v=props?CFDictionaryGetValue(props,CFSTR("Vendor Identification")):NULL, p=props?CFDictionaryGetValue(props,CFSTR("Product Identification")):NULL;
    if(v)CFStringGetCString(v,vend,64,kCFStringEncodingUTF8); if(p)CFStringGetCString(p,prod,64,kCFStringEncodingUTF8);
    printf("SCSI logical unit %d: vendor='%s' product='%s'\n",n++,vend,prod);
    IOCFPlugInInterface **plug=NULL; SInt32 score; 
    kern_return_t kr=IOCreatePlugInInterfaceForService(s,kIOSCSITaskDeviceUserClientTypeID,kIOCFPlugInInterfaceID,&plug,&score);
    if(kr!=KERN_SUCCESS||!plug){printf("  cannot open SCSITask user client: 0x%x\n",kr);continue;}
    SCSITaskDeviceInterface **dev=NULL;
    (*plug)->QueryInterface(plug,CFUUIDGetUUIDBytes(kIOSCSITaskDeviceInterfaceID),(LPVOID*)&dev);
    if(!dev){puts("  no task interface");continue;}
    IOReturn ex=(*dev)->ObtainExclusiveAccess(dev);
    printf("  exclusive access: 0x%08x%s\n",ex,ex?" (continuing without)":"");
    uint8_t tur[6]={0,0,0,0,0,0}; run(dev,"TEST UNIT READY",tur,6,NULL,0,!ex);
    uint8_t inq[6]={0x12,0,0,0,96,0}; uint8_t ib[96]={0}; run(dev,"INQUIRY",inq,6,ib,96,!ex);
    if(ib[0]||ib[4]) printf("      device type=0x%02x removable=%d vendor='%.8s' product='%.16s' rev='%.4s'\n",ib[0]&0x1f,(ib[1]>>7)&1,ib+8,ib+16,ib+32);
    uint8_t rc[10]={0x25,0,0,0,0,0,0,0,0,0}; uint8_t rb[8]={0}; run(dev,"READ CAPACITY(10)",rc,10,rb,8,!ex);
    uint32_t last=(rb[0]<<24)|(rb[1]<<16)|(rb[2]<<8)|rb[3], bs=(rb[4]<<24)|(rb[5]<<16)|(rb[6]<<8)|rb[7];
    if(bs) printf("      last LBA=%u block size=%u => %.2f GB\n",last,bs,((double)last+1)*bs/1e9);
    uint8_t rs[6]={0x03,0,0,0,18,0}; uint8_t sb[18]={0}; run(dev,"REQUEST SENSE",rs,6,sb,18,!ex);
    if(sb[0]) printf("      sense key=0x%x ASC=0x%02x ASCQ=0x%02x\n",sb[2]&0xf,sb[12],sb[13]);
    if(!ex)(*dev)->ReleaseExclusiveAccess(dev);
    (*dev)->Release(dev); IODestroyPlugInInterface(plug);
    if(cat)CFRelease(cat); if(props)CFRelease(props);
  }
  if(!n) puts("no SCSI logical units found");
  return 0;
}
