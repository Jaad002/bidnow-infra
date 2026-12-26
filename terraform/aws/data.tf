# Las contrasenas son "ephemeral" y se escriben con argumentos *_wo (write-only):
# Terraform las genera y las entrega, pero no las guarda en su estado.
ephemeral "random_password" "db_admin" {
  length  = 32
  special = false
}

ephemeral "random_password" "db_app" {
  for_each = local.environments
  length   = 32
  special  = false
}

ephemeral "random_password" "jwt" {
  for_each = local.environments
  length   = 48
  special  = false
}

resource "aws_db_subnet_group" "main" {
  name       = "bidnow"
  subnet_ids = aws_subnet.private[*].id
}

# Un solo servidor MySQL, con una base de datos y un usuario por entorno (los crea Ansible).
resource "aws_db_instance" "mysql" {
  identifier              = "bidnow"
  engine                  = "mysql"
  engine_version          = "8.4"
  instance_class          = "db.t4g.micro"
  allocated_storage       = 20
  storage_type            = "gp3"
  storage_encrypted       = true
  db_subnet_group_name    = aws_db_subnet_group.main.name
  vpc_security_group_ids  = [aws_security_group.database.id]
  publicly_accessible     = false
  backup_retention_period = var.db_backup_days
  username                = "bidnow_admin"
  password_wo             = ephemeral.random_password.db_admin.result
  password_wo_version     = var.secret_version

  # Al destruir se guarda una ultima copia. Borrala a mano si ya no la quieres.
  skip_final_snapshot       = false
  final_snapshot_identifier = "bidnow-final"
}

resource "aws_secretsmanager_secret" "db_admin" {
  name                    = "bidnow/db-admin"
  recovery_window_in_days = 0
}

resource "aws_secretsmanager_secret_version" "db_admin" {
  secret_id                = aws_secretsmanager_secret.db_admin.id
  secret_string_wo         = jsonencode({ password = ephemeral.random_password.db_admin.result })
  secret_string_wo_version = var.secret_version
}

# Lo que Terraform conoce de cada entorno.
resource "aws_secretsmanager_secret" "app" {
  for_each                = local.environments
  name                    = "bidnow/${each.key}/app"
  recovery_window_in_days = 0
}

resource "aws_secretsmanager_secret_version" "app" {
  for_each  = local.environments
  secret_id = aws_secretsmanager_secret.app[each.key].id
  secret_string_wo = jsonencode({
    DB_HOST              = aws_db_instance.mysql.address
    DB_PORT              = tostring(aws_db_instance.mysql.port)
    DB_PASSWORD          = ephemeral.random_password.db_app[each.key].result
    JWT_SECRET           = base64encode(ephemeral.random_password.jwt[each.key].result)
    AWS_REGION           = var.region
    APP_STORAGE_TYPE     = "s3"
    APP_STORAGE_BUCKET   = aws_s3_bucket.images[each.key].bucket
    APP_STORAGE_BASE_URL = "https://${aws_cloudfront_distribution.main[each.key].domain_name}"
    APP_API_BASE_URL     = "https://${aws_cloudfront_distribution.main[each.key].domain_name}"
    APP_FRONTEND_URL     = "https://${aws_cloudfront_distribution.main[each.key].domain_name}"
  })
  secret_string_wo_version = var.secret_version
}

# Lo que solo sabes tu: SENDGRID_API_KEY, EMAIL_FROM, SPRING_DATA_MONGODB_URI y, si quieres administradores,
# APP_ADMIN_EMAILS. Terraform crea el hueco vacio y el valor se escribe en la consola de AWS.
resource "aws_secretsmanager_secret" "external" {
  for_each                = local.environments
  name                    = "bidnow/${each.key}/externos"
  recovery_window_in_days = 0
}
