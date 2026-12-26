data "aws_ssm_parameter" "ubuntu" {
  name = "/aws/service/canonical/ubuntu/server/24.04/stable/current/amd64/hvm/ebs-gp3/ami-id"
}

resource "aws_key_pair" "admin" {
  key_name   = "bidnow-admin"
  public_key = var.ssh_public_key
}

resource "aws_instance" "node" {
  ami                    = data.aws_ssm_parameter.ubuntu.insecure_value
  instance_type          = var.instance_type
  subnet_id              = aws_subnet.public.id
  vpc_security_group_ids = [aws_security_group.node.id]
  key_name               = aws_key_pair.admin.key_name
  iam_instance_profile   = aws_iam_instance_profile.node.name

  # IMDSv2 obligatorio. Dos saltos: los pods estan un salto mas lejos que la maquina
  # y necesitan el rol para leer secretos y guardar fotos.
  metadata_options {
    http_tokens                 = "required"
    http_put_response_hop_limit = 2
  }

  root_block_device {
    volume_type = "gp3"
    volume_size = 30
    encrypted   = true
  }

  tags = { Name = "bidnow-node" }

  # Una imagen nueva de Ubuntu no debe recrear la maquina sin avisar.
  lifecycle {
    ignore_changes = [ami]
  }
}

resource "aws_eip" "node" {
  instance = aws_instance.node.id
  domain   = "vpc"
}

# --- Permisos de la maquina: leer sus secretos y guardar fotos. Nada mas. ---
data "aws_iam_policy_document" "ec2_assume" {
  statement {
    actions = ["sts:AssumeRole"]
    principals {
      type        = "Service"
      identifiers = ["ec2.amazonaws.com"]
    }
  }
}

resource "aws_iam_role" "node" {
  name               = "bidnow-node"
  assume_role_policy = data.aws_iam_policy_document.ec2_assume.json
}

data "aws_iam_policy_document" "node" {
  statement {
    actions   = ["secretsmanager:GetSecretValue", "secretsmanager:DescribeSecret"]
    resources = concat([for s in aws_secretsmanager_secret.app : s.arn], [for s in aws_secretsmanager_secret.external : s.arn])
  }
  statement {
    actions   = ["s3:PutObject", "s3:DeleteObject"]
    resources = [for b in aws_s3_bucket.images : "${b.arn}/images/*"]
  }
}

resource "aws_iam_role_policy" "node" {
  role   = aws_iam_role.node.id
  policy = data.aws_iam_policy_document.node.json
}

resource "aws_iam_instance_profile" "node" {
  name = "bidnow-node"
  role = aws_iam_role.node.name
}
