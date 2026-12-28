# A throwaway Ubuntu server with systemd and SSH, close enough to a new Lightsail instance.
FROM ubuntu:24.04
RUN apt-get update \
    && apt-get install -y --no-install-recommends \
        dbus iproute2 kmod openssh-server python3 python3-apt sudo systemd systemd-sysv \
    && rm -rf /var/lib/apt/lists/* \
    && useradd --create-home --shell /bin/bash ubuntu 2>/dev/null || true
RUN echo 'ubuntu ALL=(ALL) NOPASSWD:ALL' >/etc/sudoers.d/ubuntu \
    && install -d -m 700 -o ubuntu -g ubuntu /home/ubuntu/.ssh \
    && printf '#!/bin/sh\nexit 0\n' >/usr/local/bin/aws && chmod 755 /usr/local/bin/aws \
    && printf '[safe]\n\tdirectory = *\n' >/etc/gitconfig \
    && systemctl enable ssh
VOLUME ["/var/lib/containerd", "/var/lib/docker"]
STOPSIGNAL SIGRTMIN+3
CMD ["/sbin/init"]
