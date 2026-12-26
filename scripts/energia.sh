#!/usr/bin/env bash
# Enciende o apaga BidNow en AWS para no gastar. No borra nada.
# Uso, con la sesion de AWS iniciada:  ./scripts/energia.sh encender | apagar | estado
set -euo pipefail

ACTION=${1:?Indica encender, apagar o estado}
export AWS_PROFILE=${AWS_PROFILE:-bidnow} AWS_REGION=${AWS_REGION:-eu-west-1} AWS_PAGER=""
DB=bidnow

NODE=$(aws ec2 describe-instances \
  --filters Name=tag:Name,Values=bidnow-node Name=instance-state-name,Values=pending,running,stopping,stopped \
  --query 'Reservations[].Instances[].InstanceId' --output text)
[ -n "$NODE" ] || { echo "No encuentro el servidor bidnow-node" >&2; exit 1; }

node_state() { aws ec2 describe-instances --instance-ids "$NODE" --query 'Reservations[0].Instances[0].State.Name' --output text; }
db_state() { aws rds describe-db-instances --db-instance-identifier "$DB" --query 'DBInstances[0].DBInstanceStatus' --output text; }

# Un cambio a medias (backing-up, stopping...) no admite ordenes: hay que esperar a que acabe.
db_settle() {
  for _ in $(seq 80); do
    case "$(db_state)" in available | stopped) return ;; esac
    sleep 15
  done
  echo "La base de datos sigue ocupada: $(db_state)" >&2
  exit 1
}

case "$ACTION" in
  encender)
    db_settle
    if [ "$(db_state)" = stopped ]; then
      echo "Encendiendo la base de datos (unos minutos)"
      aws rds start-db-instance --db-instance-identifier "$DB" >/dev/null
      aws rds wait db-instance-available --db-instance-identifier "$DB"
    fi
    echo "Encendiendo el servidor"
    aws ec2 wait instance-stopped --instance-ids "$NODE" 2>/dev/null || true
    aws ec2 start-instances --instance-ids "$NODE" >/dev/null
    aws ec2 wait instance-status-ok --instance-ids "$NODE"
    ;;
  apagar)
    echo "Apagando el servidor"
    aws ec2 stop-instances --instance-ids "$NODE" >/dev/null
    db_settle
    if [ "$(db_state)" = available ]; then
      echo "Apagando la base de datos"
      aws rds stop-db-instance --db-instance-identifier "$DB" >/dev/null
    fi
    aws ec2 wait instance-stopped --instance-ids "$NODE"
    echo "Ojo: AWS vuelve a encender la base de datos sola a los 7 dias."
    ;;
  estado) ;;
  *) echo "Accion desconocida: $ACTION" >&2; exit 1 ;;
esac

echo "Servidor: $(node_state) | Base de datos: $(db_state)"
