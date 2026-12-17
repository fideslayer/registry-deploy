# Artifacts must survive task restarts. The registry writes them to API_ARTIFACTS_DIR,
# so they live on EFS.
resource "aws_efs_file_system" "artifacts" {
  encrypted      = true
  creation_token = "${var.name}-artifacts"
  tags           = { Name = "${var.name}-artifacts" }
}

resource "aws_efs_mount_target" "artifacts" {
  count           = 2
  file_system_id  = aws_efs_file_system.artifacts.id
  subnet_id       = local.private_subnet_ids[count.index]
  security_groups = [aws_security_group.efs.id]
}
