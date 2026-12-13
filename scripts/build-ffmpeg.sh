#!/bin/bash
# Run in the unpacked, unmodified FFmpeg 8.1.1 source directory.
set -euo pipefail
export MACOSX_DEPLOYMENT_TARGET=14.0
./configure --disable-autodetect --disable-doc --disable-debug --disable-programs \
    --enable-ffmpeg --disable-everything --disable-avdevice --disable-swscale \
    --enable-securetransport --enable-zlib --enable-network \
    --enable-protocol=file,http,tcp,tls,rtmp,rtmps \
    --enable-demuxer=flv,live_flv --enable-muxer=hls,mpegts,mp4 \
    --enable-decoder=aac,h264 --enable-encoder=aac --enable-parser=aac,h264 \
    --enable-bsf=h264_mp4toannexb,aac_adtstoasc --enable-filter=aresample,anull,aformat
make -j4 ffmpeg
