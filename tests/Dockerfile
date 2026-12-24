# The test machine: an SSH server, both dialog programs and tmux to press keys.
ARG BASE=debian:12-slim
FROM $BASE
RUN set -e; \
    if command -v apt-get >/dev/null; then \
        apt-get update -qq; \
        apt-get install -y -qq --no-install-recommends \
            openssh-server openssh-client whiptail dialog tmux procps shellcheck >/dev/null; \
    else \
        apk add --no-cache --quiet bash openssh newt dialog tmux procps shadow shellcheck; \
    fi; \
    for ui in whiptail dialog; do \
        mkdir -p "/opt/ui/$ui"; mv "$(command -v $ui)" "/opt/ui/$ui/"; \
    done
COPY ssh-setup.sh /opt/ssh-setup/
COPY lib /opt/ssh-setup/lib
COPY tests /opt/ssh-setup/tests
