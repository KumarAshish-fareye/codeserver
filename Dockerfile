# 1. Build stage for packages (Downloads code-server directly)
ARG BASE=debian:12
FROM $BASE AS packages

# ARG for version control (easy to update later)
ARG CODE_SERVER_VERSION=4.134.0

RUN apt-get update && apt-get install -y curl ca-certificates

# Detects arch (amd64/arm64) and downloads the matching .deb
RUN ARCH="$(dpkg --print-architecture)" && \
    curl -fL "https://github.com/coder/code-server/releases/download/v${CODE_SERVER_VERSION}/code-server_${CODE_SERVER_VERSION}_${ARCH}.deb" \
    -o /tmp/code-server.deb

# 2. Main stage
FROM $BASE

ENV TZ=Asia/Kolkata \
    DEBIAN_FRONTEND=noninteractive

# 3. Install dependencies
RUN apt-get update && apt-get install -y \
    curl \
    dumb-init \
    zsh \
    htop \
    locales \
    man \
    nano \
    git \
    git-lfs \
    procps \
    openssh-client \
    sudo \
    vim.tiny \
    lsb-release \
    gnupg \
    wget \
    build-essential \
    apt-transport-https \
    ca-certificates \
  && wget -qO - https://packages.adoptium.net/artifactory/api/gpg/key/public | gpg --dearmor | tee /etc/apt/trusted.gpg.d/adoptium.gpg > /dev/null \
  && echo "deb https://packages.adoptium.net/artifactory/deb $(lsb_release -cs) main" | tee /etc/apt/sources.list.d/adoptium.list \
  && git lfs install

# 4. Setup Locales
RUN sed -i "s/# en_US.UTF-8/en_US.UTF-8/" /etc/locale.gen \
  && locale-gen
ENV LANG=en_US.UTF-8

# 5. Setup User (coder)
RUN adduser --gecos '' --disabled-password coder \
  && echo "coder ALL=(ALL) NOPASSWD:ALL" >> /etc/sudoers.d/nopasswd

# 6. Install fixuid
RUN ARCH="$(dpkg --print-architecture)" \
  && curl -fsSL "https://github.com/boxboat/fixuid/releases/download/v0.5/fixuid-0.5-linux-$ARCH.tar.gz" | tar -C /usr/local/bin -xzf - \
  && chown root:root /usr/local/bin/fixuid \
  && chmod 4755 /usr/local/bin/fixuid \
  && mkdir -p /etc/fixuid \
  && printf "user: coder\ngroup: coder\n" > /etc/fixuid/config.yml

# 7. Copy and Fix Entrypoint Permissions
COPY entrypoint.sh /usr/bin/entrypoint.sh
RUN chmod +x /usr/bin/entrypoint.sh

# 8. Install code-server from the 'packages' stage
# FIX: Removed 'rm' command because build mounts are read-only/busy
RUN --mount=from=packages,src=/tmp/code-server.deb,dst=/tmp/code-server.deb \
    dpkg -i /tmp/code-server.deb

# 9. Install Node via NVM
ENV NVM_DIR=/usr/local/.nvm
ENV NODE_VERSION=18.18.0

# FIX: Create dir, install NVM/Node, grant permissions, and symlink binaries
RUN mkdir -p $NVM_DIR \
  && curl -o- https://raw.githubusercontent.com/nvm-sh/nvm/v0.40.3/install.sh | bash \
  && . "$NVM_DIR/nvm.sh" \
  && nvm install ${NODE_VERSION} \
  && nvm alias default v${NODE_VERSION} \
  && nvm use default \
  && chmod -R a+rx $NVM_DIR \
  && ln -sf $NVM_DIR/versions/node/v${NODE_VERSION}/bin/node /usr/local/bin/node \
  && ln -sf $NVM_DIR/versions/node/v${NODE_VERSION}/bin/npm /usr/local/bin/npm \
  && ln -sf $NVM_DIR/versions/node/v${NODE_VERSION}/bin/npx /usr/local/bin/npx

ENV PATH="${NVM_DIR}/versions/node/v${NODE_VERSION}/bin/:${PATH}"

# 10. Install Go
ENV GO_VERSION=1.25.14
RUN ARCH="$(dpkg --print-architecture)" \
  && curl -fsSL "https://golang.org/dl/go${GO_VERSION}.linux-$ARCH.tar.gz" | tar -C /usr/local -xzf -
ENV PATH=$PATH:/usr/local/go/bin

# 11. Install Ruby, Python, and Java
RUN apt-get update && apt-get install -y \
    ruby \
    ruby-dev \
    rubygems \
    python3 \
    temurin-8-jdk \
    temurin-17-jdk \
    temurin-21-jdk \
    maven \
  && gem install compass

# 12. Set Java 17 as default (Dynamic Architecture Fix)
RUN ARCH_LONG="$(dpkg --print-architecture)" && \
    if [ "$ARCH_LONG" = "amd64" ]; then JAVA_ARCH="amd64"; else JAVA_ARCH="arm64"; fi && \
    update-alternatives --set java /usr/lib/jvm/temurin-17-jdk-$JAVA_ARCH/bin/java && \
    update-alternatives --set javac /usr/lib/jvm/temurin-17-jdk-$JAVA_ARCH/bin/javac && \
    ln -s /usr/lib/jvm/temurin-17-jdk-$JAVA_ARCH /usr/lib/jvm/default-java

# Set JAVA_HOME
ENV JAVA_HOME=/usr/lib/jvm/default-java
ENV PATH="${JAVA_HOME}/bin:${PATH}"

# 13. Install Node Global Packages
# FIX: Symlink global packages so 'coder' can find them
RUN npm install -g bower yarn grunt \
  && ln -sf $(which bower) /usr/local/bin/bower \
  && ln -sf $(which yarn) /usr/local/bin/yarn \
  && ln -sf $(which grunt) /usr/local/bin/grunt

# 13b. Install Docker Engine (Docker-in-Docker)
# NOTE: the inner dockerd is started by entrypoint.sh and needs the container
# to be run with --privileged.
RUN install -m 0755 -d /etc/apt/keyrings \
  && curl -fsSL https://download.docker.com/linux/debian/gpg -o /etc/apt/keyrings/docker.asc \
  && chmod a+r /etc/apt/keyrings/docker.asc \
  && echo "deb [arch=$(dpkg --print-architecture) signed-by=/etc/apt/keyrings/docker.asc] https://download.docker.com/linux/debian $(. /etc/os-release && echo "$VERSION_CODENAME") stable" \
    > /etc/apt/sources.list.d/docker.list \
  && apt-get update \
  && apt-get install -y \
    docker-ce \
    docker-ce-cli \
    containerd.io \
    docker-buildx-plugin \
    docker-compose-plugin \
    iptables \
    uidmap \
  && mkdir -p /etc/docker \
  && echo '{"group": "docker", "storage-driver": "vfs"}' > /etc/docker/daemon.json \
  && usermod -aG docker coder

# 14. Final Config
ENV ENTRYPOINTD=/home/coder/entrypoint.d
EXPOSE 12345
EXPOSE 8080-8089
EXPOSE 3000-3010
EXPOSE 5173-5180
USER 1000
ENV USER=coder
WORKDIR /home/coder

ENTRYPOINT ["/usr/bin/entrypoint.sh", "--bind-addr", "0.0.0.0:12345", "."]