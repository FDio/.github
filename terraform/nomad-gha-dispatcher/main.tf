resource "nomad_job" "gha-dispatcher" {
  for_each = { for dispatcher in var.dispatchers : dispatcher.id => dispatcher }
  jobspec = templatefile(
    "${path.cwd}/nomad-gha-dispatcher.hcl.tftpl",
    {
      image     = "${each.value.image}-${each.value.namespace}:${each.value.version}",
      job_name  = "gha-dispatcher-${each.value.namespace}-${each.value.repository}",
      namespace = each.value.namespace
  })
  detach = false
}
