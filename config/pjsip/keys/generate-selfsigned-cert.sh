#!/bin/bash
# Gera um certificado self-signed para o transport-tls (5061) do Asterisk.
# Uso:   ./generate-selfsigned-cert.sh [CN] [dias]
#   CN   = Common Name / hostname do PBX (default: asterisk.local)
#   dias = validade (default: 825)
#
# Os arquivos sao criados NESTE diretorio (config/keys), que e montado em
# /etc/asterisk/keys dentro do container. Depois: pjsip reload.
#
# ATENCAO: certificado self-signed serve para teste/dev. Em producao use um
# certificado de uma CA confiavel (ou seu PKI interno).
set -euo pipefail

CN="${1:-asterisk.local}"
DAYS="${2:-825}"
DIR="$(cd "$(dirname "$0")" && pwd)"
CRT="$DIR/asterisk.crt"
KEY="$DIR/asterisk.key"

echo "Gerando certificado self-signed:"
echo "  CN    = $CN"
echo "  dias  = $DAYS"
echo "  saida = $CRT / $KEY"

openssl req -x509 -newkey rsa:2048 -nodes \
    -keyout "$KEY" \
    -out "$CRT" \
    -days "$DAYS" \
    -subj "/CN=${CN}" \
    -addext "subjectAltName=DNS:${CN}"

# Permissoes: chave legivel apenas pelo dono/grupo asterisk (uid/gid 1000).
chmod 640 "$KEY"
chmod 644 "$CRT"

echo "OK. No container, recarregue com:"
echo "  podman exec asterisk asterisk -rx \"pjsip reload\""
echo "  podman exec asterisk asterisk -rx \"pjsip show transports\"   # deve listar tls (5061)"
