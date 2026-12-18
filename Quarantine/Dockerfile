# Pier quarantine guest (prototype): a tiny Linux userland that inspects an untrusted disk image WITHOUT mounting it
# (7-Zip parses the filesystem in user space), then scans the extracted files. Runs with no network, read-only root,
# all capabilities dropped. Build: docker build -t pier-quarantine:dev Quarantine/
FROM alpine:3.20
RUN apk add --no-cache clamav 7zip file jq mtools dosfstools coreutils
COPY scan.sh make-test-image.sh release-guest.sh /usr/local/bin/
COPY pier-test.ndb /opt/pier/pier-test.ndb
RUN chmod +x /usr/local/bin/scan.sh /usr/local/bin/make-test-image.sh /usr/local/bin/release-guest.sh
