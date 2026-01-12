ARG BASE=debian:12
FROM scratch AS packages
COPY release-packages/code-server*.deb /tmp/

FROM $BASE

ENV TZ=Asia/Kolkata \
    DEBIAN_FRONTEND=noninteractive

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

RUN sed -i "s/# en_US.UTF-8/en_US.UTF-8/" /etc/locale.gen \
  && locale-gen
ENV LANG=en_US.UTF-8

RUN adduser --gecos '' --disabled-password coder \
  && echo "coder ALL=(ALL) NOPASSWD:ALL" >> /etc/sudoers.d/nopasswd

RUN ARCH="$(dpkg --print-architecture)" \
  && curl -fsSL "https://github.com/boxboat/fixuid/releases/download/v0.5/fixuid-0.5-linux-$ARCH.tar.gz" | tar -C /usr/local/bin -xzf - \
  && chown root:root /usr/local/bin/fixuid \
  && chmod 4755 /usr/local/bin/fixuid \
  && mkdir -p /etc/fixuid \
  && printf "user: coder\ngroup: coder\n" > /etc/fixuid/config.yml

COPY entrypoint.sh /usr/bin/entrypoint.sh
RUN --mount=from=packages,src=/tmp,dst=/tmp/packages dpkg -i /tmp/packages/code-server*$(dpkg --print-architecture).deb

ENV NVM_DIR=/usr/local/.nvm
ENV NODE_VERSION=16.20.2
RUN mkdir -p $NVM_DIR \
  && curl -o- https://raw.githubusercontent.com/nvm-sh/nvm/v0.40.3/install.sh | bash \
  && . "$NVM_DIR/nvm.sh" \
  && nvm install ${NODE_VERSION} \
  && nvm alias default v${NODE_VERSION} \
  && nvm use default
ENV PATH="${NVM_DIR}/versions/node/v${NODE_VERSION}/bin/:${PATH}"

ENV GO_VERSION=1.20
RUN ARCH="$(dpkg --print-architecture)" \
  && curl -fsSL "https://golang.org/dl/go${GO_VERSION}.linux-$ARCH.tar.gz" | tar -C /usr/local -xzf -
ENV PATH=$PATH:/usr/local/go/bin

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

# 8. Set Java 17 as default
# Note: Paths in Temurin repo use /usr/lib/jvm/temurin-X-jdk-[arch]
RUN ARCH_LONG="$(dpkg --print-architecture)" && \
    if [ "$ARCH_LONG" = "amd64" ]; then JAVA_ARCH="amd64"; else JAVA_ARCH="arm64"; fi && \
    update-alternatives --set java /usr/lib/jvm/temurin-17-jdk-$JAVA_ARCH/bin/java && \
    update-alternatives --set javac /usr/lib/jvm/temurin-17-jdk-$JAVA_ARCH/bin/javac

ENV JAVA_HOME=/usr/lib/jvm/temurin-17-jdk-amd64
ENV PATH="${JAVA_HOME}/bin:${PATH}"

# 9. Install Node Global Packages
RUN npm install -g bower yarn grunt

# 10. Final Config
ENV ENTRYPOINTD=/home/coder/entrypoint.d
EXPOSE 8080
USER 1000
ENV USER=coder
WORKDIR /home/coder

ENTRYPOINT ["/usr/bin/entrypoint.sh", "--bind-addr", "0.0.0.0:8080", "."]