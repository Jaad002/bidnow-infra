#!/usr/bin/env python3
"""Guarda en AWS Secrets Manager las claves de un entorno que Terraform no conoce.

Uso, con la sesion de AWS iniciada:  python3 scripts/guardar_claves.py staging | production

Lo que escribes no se ve en pantalla ni queda en ningun archivo. Pulsa Intro para dejar
un valor como estaba. Solo usa la biblioteca estandar y el programa "aws".
"""
import getpass
import json
import os
import re
import subprocess
import sys
import urllib.error
import urllib.request

NO_EMAIL = "sin-correo"  # BidNow arranca, pero no envia correos
ENV = {"AWS_PROFILE": "bidnow", "AWS_REGION": "eu-west-1", **os.environ, "AWS_PAGER": ""}


def aws(*args: str, stdin: str | None = None) -> subprocess.CompletedProcess:
    return subprocess.run(["aws", "secretsmanager", *args], input=stdin, env=ENV, capture_output=True, text=True)


def ask(label: str, current: str, check, secret: bool = True) -> str:
    read = getpass.getpass if secret else input
    while True:
        value = read(f"{label}{' [Intro: dejar el actual]' if current else ''}: ").strip() or current
        problem = check(value)
        if not problem:
            return value
        print(f"  No es valido: {problem}")


def check_mongo(env: str):
    pattern = rf"mongodb\+srv://bidnow_{env}:[^@/<>\s]+@[^@/\s]+/bidnow_{env}(\?\S*)?"
    return lambda v: None if re.fullmatch(pattern, v) else (
        f"tiene que ser mongodb+srv://bidnow_{env}:CONTRASENA@servidor/bidnow_{env}"
        " (sin < >; si la contrasena lleva @ : / o %, genera otra solo con letras y numeros)"
    )


def check_sendgrid(value: str) -> str | None:
    if value == NO_EMAIL:
        return None
    if not value.startswith("SG."):
        return "las claves de SendGrid empiezan por SG."
    if not re.fullmatch(r"SG\.[\w-]{22}\.[\w-]{43}", value):
        return (f"tiene {len(value)} caracteres y suelen ser 69: SG. + 22 + punto + 43."
                " Parece cortada, pegada dos veces o el identificador en vez de la clave")
    # Un envio vacio no manda nada, pero dice si la clave sirve: 400 = clave buena, falta el correo.
    request = urllib.request.Request(
        "https://api.sendgrid.com/v3/mail/send", data=b"{}", method="POST",
        headers={"Authorization": f"Bearer {value}", "Content-Type": "application/json"})
    try:
        urllib.request.urlopen(request, timeout=15).close()
    except urllib.error.HTTPError as e:
        detail = e.read().decode(errors="replace")[:200]
        return {400: None, 403: f"no tiene permiso para enviar correos (Mail Send): {detail}"}.get(
            e.code, f"esta bien escrita, pero SendGrid no la acepta (codigo {e.code}): {detail}")
    except OSError as e:
        print(f"  Aviso: no he podido preguntar a SendGrid ({e}). La guardo sin comprobar.")
    return None


def check_email(value: str) -> str | None:
    return None if re.fullmatch(r"[^@\s,]+@[^@\s,]+\.[^@\s,]+", value) else "no parece un correo"


def main() -> int:
    if len(sys.argv) != 2 or sys.argv[1] not in ("staging", "production"):
        print(__doc__)
        return 1
    env = sys.argv[1]
    name = f"bidnow/{env}/externos"

    found = aws("get-secret-value", "--secret-id", name, "--query", "SecretString", "--output", "text")
    if found.returncode and "can't find the specified secret value" not in found.stderr:
        print(f"No puedo leer {name}: {found.stderr.strip()}", file=sys.stderr)
        return 1
    values = json.loads(found.stdout) if found.returncode == 0 else {}
    current = values.get

    values["SPRING_DATA_MONGODB_URI"] = ask("Direccion de MongoDB", current("SPRING_DATA_MONGODB_URI", ""), check_mongo(env))
    values["SENDGRID_API_KEY"] = ask(f"Clave de SendGrid (o escribe {NO_EMAIL})", current("SENDGRID_API_KEY", ""), check_sendgrid)
    values["EMAIL_FROM"] = ask("Correo remitente", current("EMAIL_FROM", ""), check_email, secret=False)
    values["APP_ADMIN_EMAILS"] = ask(
        "Correo del administrador de BidNow (opcional)", current("APP_ADMIN_EMAILS", ""),
        lambda v: next(filter(None, map(check_email, v.split(","))), None) if v else None, secret=False)

    saved = aws("put-secret-value", "--secret-id", name, "--secret-string", "file:///dev/stdin", stdin=json.dumps(values))
    if saved.returncode:
        print(f"No se ha guardado: {saved.stderr.strip()}", file=sys.stderr)
        return 1
    print(f"Guardado en {name}: {', '.join(k for k, v in values.items() if v)}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
