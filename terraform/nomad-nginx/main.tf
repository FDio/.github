resource "nomad_job" "nomad_job" {
  jobspec = file("${path.cwd}/job.hcl")
  hcl2 {
    vars = {
        version = "stable"
    }
  }
  detach = false
}
