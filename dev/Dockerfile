# Swift, xtool and the iPhone USB service, so nothing has to be installed on the host.
FROM swift:6.4
RUN apt-get update && apt-get install -y --no-install-recommends curl usbmuxd libimobiledevice-utils && rm -rf /var/lib/apt/lists/*
ADD --checksum=sha256:7cab2f13ae19225909b64b3a82db4018f360ce54dd75f59de6865e64ea025ef3 \
    https://github.com/xtool-org/xtool/releases/download/1.27.0/xtool-x86_64.AppImage /opt/xtool.AppImage
# AppImages mount themselves with FUSE, which containers lack, so unpack it.
RUN cd /opt && chmod +x xtool.AppImage && ./xtool.AppImage --appimage-extract >/dev/null && rm xtool.AppImage \
    && chmod -R a+rX squashfs-root && ln -s /opt/squashfs-root/AppRun /usr/local/bin/xtool
RUN userdel ubuntu
COPY --chmod=755 entrypoint.sh /entrypoint.sh
ENTRYPOINT ["/entrypoint.sh"]
