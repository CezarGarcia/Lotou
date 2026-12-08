#!/usr/bin/env python3
"""Gera a configuração da demo pública do Lotou (ADR 39). Só usa a biblioteca padrão e o openssl.

    python3 deploy/gerar-configuracao.py lotou.duckdns.org

Faz duas coisas:

1. Cria o `.env` da raiz, com o domínio e segredos novos (senhas, chaves de assinatura dos
   ingressos, segredos das contas de serviço). Se o `.env` já existe, não o toca: os bancos foram
   criados com as senhas dele, e trocá-las sem apagar os volumes (`make demo-reset`) quebraria tudo.
2. Gera `deploy/lotou-realm.demo.json`, o realm do Keycloak com o endereço da loja e os segredos
   do `.env`. Pode rodar de novo à vontade: o arquivo é refeito a cada vez.
"""
import base64
import json
import secrets
import subprocess
import sys
from pathlib import Path

RAIZ = Path(__file__).resolve().parent.parent
ENV = RAIZ / ".env"
REALM_ORIGEM = RAIZ / "infra" / "keycloak" / "lotou-realm.json"
REALM_DESTINO = RAIZ / "deploy" / "lotou-realm.demo.json"

# Clientes do realm cujo segredo vem do .env; o lotou-smoke não é usado na demo e recebe um aleatório.
SEGREDOS_DOS_CLIENTES = {
    "lotou-seed": "SEED_CLIENT_SECRET",
    "order-service": "ORDER_SERVICE_CLIENT_SECRET",
    "notification-service": "NOTIFICATION_CLIENT_SECRET",
}


def segredo() -> str:
    return secrets.token_hex(24)


def par_de_chaves_ed25519() -> tuple[str, str]:
    """Chave privada (PKCS#8) e pública (SPKI) em base64 DER, o formato que o .env.example usa."""
    try:
        privada = subprocess.run(
            ["openssl", "genpkey", "-algorithm", "ed25519", "-outform", "DER"],
            check=True, capture_output=True,
        ).stdout
        publica = subprocess.run(
            ["openssl", "pkey", "-inform", "DER", "-pubout", "-outform", "DER"],
            check=True, capture_output=True, input=privada,
        ).stdout
    except (OSError, subprocess.CalledProcessError) as erro:
        sys.exit(f"Não consegui gerar a chave Ed25519 com o openssl ({erro}). Instale o openssl e tente de novo.")
    return base64.b64encode(privada).decode(), base64.b64encode(publica).decode()


def ler_env() -> dict[str, str]:
    valores = {}
    for linha in ENV.read_text().splitlines():
        if linha.strip() and not linha.startswith("#") and "=" in linha:
            chave, _, valor = linha.partition("=")
            valores[chave.strip()] = valor.strip()
    return valores


def criar_env(dominio: str) -> None:
    if ENV.exists():
        print(f"{ENV.name} já existe: mantido como está.")
        return
    privada, publica = par_de_chaves_ed25519()
    linhas = [
        "# Gerado por deploy/gerar-configuracao.py. Não vai para o Git. Não apague com o ambiente no ar:",
        "# os bancos foram criados com estas senhas (para recomeçar, `make demo-reset`).",
        f"APP_DOMAIN={dominio}",
        f"KEYCLOAK_PUBLIC_URL=https://auth.{dominio}",
        "TRACE_SAMPLE_PERCENT=10",
        "POSTGRES_USER=lotou",
        f"POSTGRES_PASSWORD={segredo()}",
        f"KEYCLOAK_DB_PASSWORD={segredo()}",
        f"INVENTORY_DB_PASSWORD={segredo()}",
        f"ORDERS_DB_PASSWORD={segredo()}",
        f"PAYMENTS_DB_PASSWORD={segredo()}",
        f"CHECKIN_DB_PASSWORD={segredo()}",
        f"OBSERVER_DB_PASSWORD={segredo()}",
        f"CPF_HASH_KEY={segredo()}",
        f"TICKET_SIGNING_KEY={privada}",
        f"TICKET_PUBLIC_KEY={publica}",
        f"TICKET_QR_KEY={segredo()}",
        "RABBITMQ_USER=lotou",
        f"RABBITMQ_PASSWORD={segredo()}",
        "KEYCLOAK_ADMIN=admin",
        f"KEYCLOAK_ADMIN_PASSWORD={segredo()}",
        f"SEED_CLIENT_SECRET={segredo()}",
        f"ORDER_SERVICE_CLIENT_SECRET={segredo()}",
        f"NOTIFICATION_CLIENT_SECRET={segredo()}",
        f"GRAFANA_ADMIN_PASSWORD={segredo()}",
        "",
    ]
    ENV.write_text("\n".join(linhas))
    ENV.chmod(0o600)
    print(f"{ENV.name} criado (somente você o lê).")


def gerar_realm(env: dict[str, str]) -> None:
    dominio = env["APP_DOMAIN"]
    loja = f"https://{dominio}"
    realm = json.loads(REALM_ORIGEM.read_text())
    for cliente in realm["clients"]:
        if cliente["clientId"] == "lotou-web":
            cliente["rootUrl"] = loja
            cliente["redirectUris"] = [f"{loja}/*"]
            cliente["webOrigins"] = [loja]
            cliente["attributes"]["post.logout.redirect.uris"] = f"{loja}/*"
        elif cliente["clientId"] in SEGREDOS_DOS_CLIENTES:
            cliente["secret"] = env[SEGREDOS_DOS_CLIENTES[cliente["clientId"]]]
        elif "secret" in cliente:
            cliente["secret"] = segredo()
    REALM_DESTINO.write_text(json.dumps(realm, indent=2, ensure_ascii=False) + "\n")
    REALM_DESTINO.chmod(0o600)
    print(f"{REALM_DESTINO.relative_to(RAIZ)} gerado para {dominio}.")


def main() -> None:
    if len(sys.argv) != 2 or "." not in sys.argv[1]:
        sys.exit("Uso: python3 deploy/gerar-configuracao.py <domínio>   (por exemplo, lotou.duckdns.org)")
    criar_env(sys.argv[1].lower().strip())
    gerar_realm(ler_env())


if __name__ == "__main__":
    main()
