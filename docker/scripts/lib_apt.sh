# lib_apt.sh - Docker build script apt library.
#              For import only.

# Copyright (c) 2024 Cisco and/or its affiliates.
# Licensed under the Apache License, Version 2.0 (the "License");
# you may not use this file except in compliance with the License.
# You may obtain a copy of the License at:
#
#     http://www.apache.org/licenses/LICENSE-2.0
#
# Unless required by applicable law or agreed to in writing, software
# distributed under the License is distributed on an "AS IS" BASIS,
# WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
# See the License for the specific language governing permissions and
# limitations under the License.

# Don't import more than once.
if [ -n "$(alias lib_apt_imported 2> /dev/null)" ] ; then
    return 0
fi
alias lib_apt_imported=true

select_dind_image() {
    local input_image="$1"

    case "$input_image" in
        "ubuntu:22.04")
            echo "cruizba/ubuntu-dind:jammy-29.8.2|true"
            ;;
        "ubuntu:24.04")
            echo "cruizba/ubuntu-dind:noble-29.8.2|true"
            ;;
        "ubuntu:26.04")
            echo "cruizba/ubuntu-dind:resolute-29.8.2|true"
            ;;
        *)
            echo "$input_image|false"
            ;;
    esac
}

export DOT_GITHUB_DOCKER_SCRIPTS=${DOT_GITHUB_DOCKER_SCRIPTS:-"$(dirname $BASH_SOURCE)"}
. "$DOT_GITHUB_DOCKER_SCRIPTS/lib_common.sh"
. "$DOT_GITHUB_DOCKER_SCRIPTS/lib_csit.sh"

dump_apt_package_list() {
    branchname="$(echo $branch | sed -e 's,/,_,')"
    dpkg -l > \
         "$PROD_LOG_DIR/$FDIOTOOLS_IMAGENAME-$branchname-apt-packages.log"
}

apt_install_packages() {
    apt-get install -y --allow-downgrades --allow-remove-essential \
            --allow-change-held-packages $@
}

generate_apt_dockerfile_common() {
    local executor_os_name="$1"
    local executor_image="$2"
    local dpkg_arch="$(dpkg --print-architecture)"

    cat <<EOF >>"$DOCKERFILE"

# Create download dir to cache external tarballs
WORKDIR $PROD_ROOT_DOWNLOADS_DIR

# Copy-in temporary build tree containing
# .github, vpp, & csit git repos
WORKDIR $PROD_DOCKER_BUILD
COPY . .

# Build Environment Variables
ENV DEBIAN_FRONTEND="noninteractive"
ENV FDIOTOOLS_IMAGE="$executor_image"
ENV DOT_GITHUB_DIR="$PROD_DOT_GITHUB_DIR"
ENV PATH="\$PATH:$PROD_DOT_GITHUB_DIR/docker/scripts"

# Retry apt downloads to handle transient mirror failures
RUN echo 'Acquire::Retries "3";' > /etc/apt/apt.conf.d/80-retries

# Configure locales
RUN apt-get update -qq \\
  && apt-get install -y \\
        apt-utils \\
        locales \\
  && sed -i 's/# \(en_US\.UTF-8 .*\)/\1/' /etc/locale.gen \\
  && locale-gen en_US.UTF-8 \\
  && dpkg-reconfigure --frontend=noninteractive locales \\
  && update-locale LANG=en_US.UTF-8 \\
  && TZ=Etc/UTC && ln -snf /usr/share/zoneinfo/\$TZ /etc/localtime && echo \$TZ > /etc/timezone \\
  && rm -r /var/lib/apt/lists/*
ENV LANG="en_US.UTF-8" LANGUAGE="en_US" LC_ALL="en_US.UTF-8"

# Install baseline packages (minimum build & utils).
#
# Python build from source requirements:
#        build-essential
#
# TODO:  Fix broken project requirement install targets
#        graphviz         for doxygen (HICN)
#        doxygen          for doxygen (HICN)
#        libffi-dev       for python cffi install (Ubuntu24.04/VPP/aarch64)
#        liblapack-dev    for python numpy/scipy (CSIT/aarch64)
#        libopenblas-dev  for python numpy/scipy (CSIT/aarch64)
#        libpcap-dev      for python pypcap install (CSIT)
#        sshpass          for CSIT jobs
#        skopeo           for executor image tag management
#
RUN apt-get update -qq \\
  && apt-get install -y \\
             apt-transport-https \\
             busybox-static \\
             curl \\
             ca-certificates \\
             default-jdk \\
             default-jre \\
             dnsutils \\
             doxygen \\
             emacs \\
             facter \\
             gawk \\
             gdb \\
             gfortran \\
             git \\
             git-review \\
             gnupg \\
             gnupg-agent \\
             graphviz \\
             iproute2 \\
             iputils-clockdiff \\
             iputils-ping \\
             iputils-tracepath \\
             jq \\
             libffi-dev \\
             liblapack-dev \\
             libopenblas-dev \\
             libpcap-dev \\
             libxml-xpath-perl \\
             make \\
             pkg-config \\
             python3-pip \\
             python3-venv \\
             python3-virtualenv \\
             rsync \\
             ruby-dev \\
             skopeo \\
             software-properties-common \\
             sshpass \\
             sysstat \\
             sudo \\
             traceroute \\
             tree \\
             vim \\
             wget \\
             xmlstarlet \\
             xz-utils \\
  && install -m 0755 -d /etc/apt/keyrings \\
  && curl -fsSL https://packagecloud.io/fdio/master/gpgkey \\
       | gpg --dearmor -o /etc/apt/keyrings/fdio_master-archive-keyring.gpg \\
  && chmod 0644 /etc/apt/keyrings/fdio_master-archive-keyring.gpg \\
  && . /etc/os-release \\
  && fdio_repo="https://packagecloud.io/fdio/master/\${ID}" \\
  && if curl -fsSL -o /dev/null "\${fdio_repo}/dists/\${VERSION_CODENAME}/Release" ; then \\
         echo "deb [signed-by=/etc/apt/keyrings/fdio_master-archive-keyring.gpg] \${fdio_repo}/ \${VERSION_CODENAME} main" \\
              > /etc/apt/sources.list.d/fdio_master.list ; \\
     else \\
         echo "WARNING: fd.io packagecloud repo not yet published for \${ID}/\${VERSION_CODENAME}; skipping fd.io apt source" ; \\
     fi \\
  && rm -rf /var/lib/apt/lists/*

# Install terraform for CSIT
#
RUN wget https://releases.hashicorp.com/terraform/1.7.3/terraform_1.7.3_linux_$dpkg_arch.zip \\
  && unzip terraform_1.7.3_linux_$dpkg_arch.zip \\
  && mv terraform /usr/bin \\
  && rm -f terraform_1.7.3_linux_$dpkg_arch.zip

# Install uv for 'make test'
#
COPY --from=ghcr.io/astral-sh/$UV_VERSION_DIGEST /uv /uvx /usr/local/bin/
EOF

    if [ "$executor_os_name" = "$COVERITY_OS_NAME" ] && \
        [ "$OS_ARCH" = "$COVERITY_OS_ARCH" ] ; then
#   TODO: when periodic-build-coverity-tools-image.yml is operational
#         cat <<EOF >>"$DOCKERFILE"

# # Install pinned Coverity tools
# #
# COPY --from=$COVERITY_TOOLS_IMAGE:$COVERITY_TOOLS_VERSION $PROD_BLACK_DUCK_DIR $PROD_BLACK_DUCK_DIR
# EOF
        generate_apt_dockerfile_setup_coverity
    fi

    generate_apt_dockerfile_install_golang
    cat <<EOF >>"$DOCKERFILE"

# Install vpp packages for supported branches
#
RUN apt-get update -qq \\
  && dbld_vpp_install_packages.sh \\
  && rm -r /var/lib/apt/lists/*

# Install csit packages for supported branches
#
RUN apt-get update -qq \\
  && dbld_csit_install_packages.sh \\
  && rm -r /var/lib/apt/lists/*
EOF
}

generate_apt_dockerfile_clean() {
    cat <<EOF >>"$DOCKERFILE"

# Clean up copy-in build tree
RUN dbld_dump_build_logs.sh \\
  && apt-get -y autoremove \\
  && rm -rf "/tmp/*" "/root/.ccache"
EOF
}

generate_apt_dockerfile_install_golang() {
    local go_tarball_arch="amd64"

    if [ "$OS_ARCH" = "aarch64" ] ; then
        go_tarball_arch="arm64"
    fi

    cat <<EOF >>"$DOCKERFILE"

# Install golang for HostStack Test (HST) jobs
#
ENV GOPATH=/go
ENV GOROOT=/usr/local/go
ENV PATH=\$GOPATH/bin:/usr/local/go/bin:\$PATH
RUN rm -rf /usr/local/go /usr/bin/go \\
    && wget -P /tmp "https://go.dev/dl/go${DOCKER_GOLANG_VERSION}.linux-${go_tarball_arch}.tar.gz" \\
    && tar -C /usr/local -xzf "/tmp/go${DOCKER_GOLANG_VERSION}.linux-${go_tarball_arch}.tar.gz" \\
    && rm "/tmp/go${DOCKER_GOLANG_VERSION}.linux-${go_tarball_arch}.tar.gz" \\
    && ln -s /usr/local/go/bin/go /usr/bin/go \\
    && echo -n "\nGOPATH=\$GOPATH\nGOROOT=\$GOROOT" | tee -a /etc/environment \\
    && mkdir -p "\$GOPATH/src" "\$GOPATH/bin" && chmod -R 777 "\$GOPATH"
EOF
}

generate_apt_dockerfile_setup_coverity() {
    if [ -n "${PROD_BLACK_DUCK_BIN:-}" ] ; then
    cat <<EOF >>"$DOCKERFILE"

# Set Coverity build tools for static analysis
#
ENV BLACK_DUCK_BIN=$PROD_BLACK_DUCK_BIN
ENV PATH=\$PATH:$PROD_BLACK_DUCK_BIN
EOF
    else
        echo "ERROR: Coverity static analysis tools not installed!"
        exit 1
    fi
}

# Generate apt dockerfile
builder_generate_apt_dockerfile() {
    local executor_os_name="$1"
    local executor_image="$2"
    local vpp_install_skip_sysctl_envvar="";

    generate_apt_dockerfile_common "$executor_os_name" "$executor_image"
    cat <<EOF >>"$DOCKERFILE"

# Install LF-IT requirements
ENV LF_VENV="/root/lf-venv"
RUN apt-get update -qq \\
  && dbld_lfit_requirements.sh \\
  && rm -r /var/lib/apt/lists/*

# Install packagecloud requirements
RUN gem install rake package_cloud

# CI Runtime Environment
WORKDIR /
$vpp_install_skip_sysctl_envvar
ENV VPP_ZOMBIE_NOCHECK="1"
ENV CCACHE_DIR="/scratch/ccache"
ENV CCACHE_MAXSIZE="10G"
EOF
    generate_apt_dockerfile_clean
}

generate_apt_dockerfile() {
    local executor_os_name="$1"
    local from_image="$2"
    local executor_image="$3"
    local is_dind_image="false"

    IFS="|" read -r from_image is_dind_image <<< "$(select_dind_image "$from_image")"

    cat <<EOF  >"$DOCKERIGNOREFILE"
**/__pycache__
*.pyc
EOF
    cat <<EOF  >"$DOCKERFILE"
FROM $from_image AS builder-executor-image
LABEL Description="FD.io CI 'builder' executor docker image for $executor_os_name/$OS_ARCH"
LABEL Vendor="fd.io"
LABEL Version="$DOCKER_TAG"
EOF
    if [ "$is_dind_image" = "true" ] ; then
        cat <<EOF >>"$DOCKERFILE"
# Remove extraneous environment variable(s) created in "$from_image"
ENV DEBUG=
EOF
    fi

    builder_generate_apt_dockerfile "$executor_os_name" "$executor_image"
}
