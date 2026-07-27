#!/bin/bash
# Entrypoint do container Asterisk.
# Roda sob tini (PID1). Executa o Asterisk em foreground e faz graceful
# shutdown ao receber SIGTERM (drena chamadas ativas antes de sair).
set -e

ast_pid=""

term_handler() {
    if [ -n "$ast_pid" ] && kill -0 "$ast_pid" 2>/dev/null; then
        echo "[entrypoint] SIGTERM recebido -> core stop gracefully"
        asterisk -rx "core stop gracefully" || kill -TERM "$ast_pid"
        wait "$ast_pid"
    fi
    exit 0
}
trap term_handler SIGTERM SIGINT

# Garante que o diretorio de runtime (socket asterisk.ctl) exista e seja gravavel.
mkdir -p /var/run/asterisk 2>/dev/null || true

# Foreground (-f): nao daemoniza, mantem o container vivo e loga no stdout.
# "$@" vem do CMD (ex: -vvv).
asterisk -f "$@" &
ast_pid=$!

wait "$ast_pid"
