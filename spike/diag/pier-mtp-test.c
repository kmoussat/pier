// Pier spike: MTP round-trip test with libmtp. Lists storages and the top level of the first storage, then (with --write) creates
// a folder "Pier-test", uploads a small file, downloads it back, compares, and deletes both. Needs root on macOS (ptpcamerad holds the interface).
// Build: clang -I/opt/homebrew/include -L/opt/homebrew/lib -lmtp -o pier-mtp-test pier-mtp-test.c
#include <stdio.h>
#include <string.h>
#include <stdlib.h>
#include <unistd.h>
#include <libmtp.h>
int main(int argc, char **argv) {
  int dowrite = argc > 1 && !strcmp(argv[1], "--write");
  setvbuf(stdout, NULL, _IONBF, 0); LIBMTP_Init(); puts("init ok, connecting...");
  LIBMTP_mtpdevice_t *d = LIBMTP_Get_First_Device();
  if (!d) { puts("no MTP device (or interface busy: run as root)"); return 1; }
  puts("connected"); char *m = LIBMTP_Get_Modelname(d); printf("model: %s\n", m ? m : "?");
  if (LIBMTP_Get_Storage(d, LIBMTP_STORAGE_SORTBY_NOTSORTED)) { puts("could not read storage"); LIBMTP_Dump_Errorstack(d); return 1; }
  for (LIBMTP_devicestorage_t *s = d->storage; s; s = s->next)
    printf("storage %u: %s, %.1f GB free of %.1f GB\n", s->id, s->StorageDescription ? s->StorageDescription : "?", s->FreeSpaceInBytes / 1e9, s->MaxCapacity / 1e9);
  LIBMTP_devicestorage_t *st = d->storage; if (!st) return 1; puts("listing root...");
  LIBMTP_file_t *f = LIBMTP_Get_Files_And_Folders(d, st->id, 0xffffffff), *it;
  int nf = 0, nd = 0; for (it = f; it; it = it->next) { if (it->filetype == LIBMTP_FILETYPE_FOLDER) { nd++; printf("  [dir] %s\n", it->filename); } else nf++; }
  printf("top level: %d folders, %d files\n", nd, nf);
  if (dowrite) {
    uint32_t folder = LIBMTP_Create_Folder(d, "Pier-test", 0xffffffff, st->id);
    printf("create folder: %s (id %u)\n", folder ? "ok" : "FAILED", folder);
    if (folder) {
      const char *data = "pier mtp round trip\n"; char tmp[] = "/tmp/pier-mtp-XXXXXX"; int fd = mkstemp(tmp); write(fd, data, strlen(data)); close(fd);
      LIBMTP_file_t *up = LIBMTP_new_file_t(); up->filename = strdup("pier-test.txt"); up->filesize = strlen(data); up->parent_id = folder; up->storage_id = st->id; up->filetype = LIBMTP_FILETYPE_TEXT;
      int r = LIBMTP_Send_File_From_File(d, tmp, up, NULL, NULL); printf("upload: %s (id %u)\n", r ? "FAILED" : "ok", up->item_id);
      if (!r) {
        char back[] = "/tmp/pier-mtp-back-XXXXXX"; int fb = mkstemp(back); close(fb);
        r = LIBMTP_Get_File_To_File(d, up->item_id, back, NULL, NULL); printf("download: %s\n", r ? "FAILED" : "ok");
        if (!r) { char cmd[200]; snprintf(cmd, sizeof cmd, "cmp %s %s && echo contents-identical", tmp, back); system(cmd); }
        unlink(back);
        printf("delete file: %s\n", LIBMTP_Delete_Object(d, up->item_id) ? "FAILED" : "ok");
      }
      unlink(tmp);
      printf("delete folder: %s\n", LIBMTP_Delete_Object(d, folder) ? "FAILED" : "ok");
    }
  }
  LIBMTP_Release_Device(d); return 0; }
