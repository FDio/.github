# Nomad
variable "dispatchers" {
  type = list(object({
    id         = number
    image      = string
    namespace  = string
    repository = string
    version    = string
  }))
  default = [
    {
      id         = 1
      image      = "ghcr.io/fdio/gha-dispatcher"
      namespace  = "prod"
      repository = "fdio-github"
      version    = "2.7.2"
    },
#    {
#      id         = 2
#      image      = "ghcr.io/fdio/gha-dispatcher"
#      namespace  = "sandbox"
#      repository = "fdio-github"
#      version    = "2.7.2"
#    },
    {
      id         = 3
      image      = "ghcr.io/fdio/gha-dispatcher"
      namespace  = "prod"
      repository = "fdio-csit"
      version    = "2.7.2"
    },
    {
      id         = 4
      image      = "ghcr.io/fdio/gha-dispatcher"
      namespace  = "prod"
      repository = "fdio-vpp"
      version    = "2.7.2"
    },
#    {
#      id         = 5
#      image      = "ghcr.io/fdio/gha-dispatcher"
#      namespace  = "sandbox"
#      repository = "fdio-csit"
#      version    = "2.7.2"
#    },
    {
      id         = 6
      image      = "ghcr.io/fdio/gha-dispatcher"
      namespace  = "sandbox"
      repository = "fdio-vpp"
      version    = "2.7.2"
    }
  ]
}
