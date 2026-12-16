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
<<<<<<< PATCH SET (913d65 terraform: gha-dispather bump)
      version    = "2.7.2"
=======
      version    = "2.7.0"
>>>>>>> BASE      (b161bf gha: dispatcher fix)
    },
<<<<<<< PATCH SET (913d65 terraform: gha-dispather bump)
#    {
#      id         = 2
#      image      = "ghcr.io/fdio/gha-dispatcher"
#      namespace  = "sandbox"
#      repository = "fdio-github"
#      version    = "2.7.2"
#    },
=======
    {
      id         = 2
      image      = "ghcr.io/fdio/gha-dispatcher"
      namespace  = "sandbox"
      repository = "fdio-github"
      version    = "2.7.0"
    },
>>>>>>> BASE      (b161bf gha: dispatcher fix)
    {
      id         = 3
      image      = "ghcr.io/fdio/gha-dispatcher"
      namespace  = "prod"
      repository = "fdio-csit"
<<<<<<< PATCH SET (913d65 terraform: gha-dispather bump)
      version    = "2.7.2"
=======
      version    = "2.7.0"
>>>>>>> BASE      (b161bf gha: dispatcher fix)
    },
    {
      id         = 4
      image      = "ghcr.io/fdio/gha-dispatcher"
      namespace  = "prod"
      repository = "fdio-vpp"
      version    = "2.7.2"
    },
<<<<<<< PATCH SET (913d65 terraform: gha-dispather bump)
#    {
#      id         = 5
#      image      = "ghcr.io/fdio/gha-dispatcher"
#      namespace  = "sandbox"
#      repository = "fdio-csit"
#      version    = "2.7.2"
#    },
=======
    {
      id         = 5
      image      = "ghcr.io/fdio/gha-dispatcher"
      namespace  = "sandbox"
      repository = "fdio-csit"
      version    = "2.7.0"
    },
>>>>>>> BASE      (b161bf gha: dispatcher fix)
    {
      id         = 6
      image      = "ghcr.io/fdio/gha-dispatcher"
      namespace  = "sandbox"
      repository = "fdio-vpp"
<<<<<<< PATCH SET (913d65 terraform: gha-dispather bump)
      version    = "2.7.2"
=======
      version    = "2.7.0"
>>>>>>> BASE      (b161bf gha: dispatcher fix)
    }
  ]
}
