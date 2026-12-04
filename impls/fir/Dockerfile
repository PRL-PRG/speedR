# speedR's image for FIŘ (node/speedr-node image): the toolchain image GNU R
# builds in, plus what r-compile-server's benchmark instructions install
# (benchmarks/README.md): libbfd for rcp's stencil extractor; LLVM 17, gRPC,
# protobuf, Abseil and xxHash for the rsh client; git, for fetch.sh; and a
# JDK 26 for the compile server, which also runs the C compiler at run time
# (GCC 16, the toolchain's). The Ubuntu snapshot has no JDK 26, so it is
# Eclipse Temurin's, pinned. A layer of its own: the toolchain image, and with
# it every GNU R build id, stays as it is.
FROM speedr-toolchain
RUN apt-get -o Acquire::Retries=10 -o APT::Update::Error-Mode=any update \
 && DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends \
        binutils-dev git pkg-config llvm-17-dev \
        libgrpc++-dev protobuf-compiler protobuf-compiler-grpc libprotobuf-dev libabsl-dev libxxhash-dev \
 && rm -rf /var/lib/apt/lists/*
ARG JDK=https://github.com/adoptium/temurin26-binaries/releases/download/jdk-26.0.2.1%2B1/OpenJDK26U-jdk_x64_linux_hotspot_26.0.2.1_1.tar.gz
ARG JDK_SHA256=451c12e68747bcfa2fb5a2c16b00483fedb9fa6d77bc962d30957f76ac17044d
RUN curl -fsSL -o /tmp/jdk.tar.gz "$JDK" \
 && echo "$JDK_SHA256  /tmp/jdk.tar.gz" | sha256sum -c - \
 && mkdir -p /opt/jdk && tar -xzf /tmp/jdk.tar.gz -C /opt/jdk --strip-components=1 && rm /tmp/jdk.tar.gz \
 && /opt/jdk/bin/java -version
ENV JAVA_HOME=/opt/jdk PATH=/opt/jdk/bin:$PATH
