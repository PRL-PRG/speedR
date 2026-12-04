# speedR's image for FIŘ (node/speedr-node image): the toolchain image GNU R
# builds in, plus what r-compile-server's benchmark instructions install
# (benchmarks/README.md): libbfd for rcp's stencil extractor; LLVM 17, gRPC,
# protobuf, Abseil and xxHash for the rsh client; a JDK for the compile server,
# which also runs the C compiler at run time (GCC 16, the toolchain's); git,
# for fetch.sh. A layer of its own: the toolchain image, and with it every
# GNU R build id, stays as it is.
FROM speedr-toolchain
RUN apt-get update \
 && DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends \
        binutils-dev git pkg-config llvm-17-dev \
        libgrpc++-dev protobuf-compiler protobuf-compiler-grpc libprotobuf-dev libabsl-dev libxxhash-dev \
        openjdk-26-jdk-headless \
 && rm -rf /var/lib/apt/lists/*
