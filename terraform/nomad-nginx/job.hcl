variable "datacenter" {
  # Set the `NOMAD_VAR_datacenter` environment variable to override the
  # default for the task.
  type    = string
  default = "yul1"
}

variable "constraint_arch" {
  # Set the `NOMAD_VAR_constraint_arch` environment variable to override the
  # default for the task.
  type    = string
  default = "amd64"
}

variable "constraint_class" {
  # Set the `NOMAD_VAR_constraint_class` environment variable to override the
  # default for the task.
  type    = string
  default = "builder"
}

variable "cpu" {
  # Set the `NOMAD_VAR_cpu` environment variable to override the
  # default for the task.
  type    = number
  default = 16000
}

variable "version" {
  # Set the `NOMAD_VAR_version` environment variable to override the
  # default for the task.
  type    = string
  default = "stable"
}

variable "memory" {
  # Set the `NOMAD_VAR_memory` environment variable to override the
  # default for the task.
  type    = number
  default = 16384
}

job "nginx" {
  datacenters = [var.datacenter]
  type        = "service"

  update {
    max_parallel      = 1
    health_check      = "checks"
    min_healthy_time  = "10s"
    healthy_deadline  = "1m"
    progress_deadline = "3m"
    canary            = 1
    auto_promote      = true
    auto_revert       = true
  }

  group "nginx" {
    count = 4
    volume "nginx-volume-1" {
      type      = "host"
      read_only = false
      source    = "prod-volume-data1-1"
    }
    restart {
      interval = "30m"
      attempts = 40
      delay    = "15s"
      mode     = "delay"
    }
    constraint {
      attribute = "$${attr.cpu.arch}"
      value     = var.constraint_arch
    }
    constraint {
      attribute = "$${node.class}"
      value     = var.constraint_class
    }
    network {
      port "nginx" {
        static = 8080
        to     = 8080
      }
    }

    task "nginx" {
      driver = "docker"
      config {
        image = "nginx:${var.version}"
        ports = ["nginx"]

        mount {
          type   = "bind"
          source = "local"
          target = "/etc/nginx/conf.d/"
        }
      }
      volume_mount {
        volume      = "nginx-volume-1"
        destination = "/volume"
        read_only   = false
      }

      template {
        destination   = "local/caching.conf"
        data          = <<EOH
# Global Cache settings
proxy_cache_path /volume/nginx_cache
                 levels=2:2
                 keys_zone=nginx_cache:500m
                 inactive=3650d
                 max_size=1000g
                 min_free=5g
                 loader_files=1000
                 loader_sleep=50ms
                 loader_threshold=300ms
                 use_temp_path=off;

# Log with cache status
log_format cachelog '$remote_addr [$time_local] "$request" $status "$http_user_agent" "$upstream_cache_status"';

server {
    listen 8080;

    resolver 1.1.1.1 8.8.8.8 valid=300s ipv6=off;
    resolver_timeout 5s;

    location / {
        # Route dynamically to whatever host the client requested
        proxy_pass http://$http_host$request_uri;
        proxy_http_version 1.1;

        proxy_set_header Host $http_host;
        proxy_set_header Connection "";
        proxy_set_header Proxy-Connection "";
        proxy_set_header X-Real-IP $remote_addr;
        proxy_set_header X-Forwarded-For $proxy_add_x_forwarded_for;
        proxy_set_header X-Forwarded-Proto $scheme;

        proxy_cache nginx_cache;
        proxy_cache_key "$scheme$request_method$http_host$request_uri";
        proxy_cache_methods GET HEAD;

        # Cache on the 1st request instead of waiting for 3 hits
        proxy_cache_min_uses 1;

        # Avoid caching 302 temporary redirects (breaks signed S3/GitHub links)
        proxy_cache_valid 200 301 60m;
        proxy_cache_valid 404 1m;

        # Prevent upstream headers from disabling your cache
        proxy_ignore_headers Cache-Control Expires Set-Cookie;
        proxy_hide_header Set-Cookie;

        proxy_cache_revalidate on;
        proxy_cache_use_stale error timeout updating http_500 http_502
                              http_503 http_504;
        proxy_cache_background_update on;
        proxy_cache_lock on;

        add_header X-Cache-Status $upstream_cache_status always;
    }

    # Stats endpoint
    location = /nginx_status {
        stub_status;
    }
}
EOH
      }

      service {
        name = "nginx"
        port = "nginx"
        tags = [ "nginx$${NOMAD_ALLOC_INDEX}" ]
        check {
          name            = "Nginx Check Live"
          type            = "http"
          path            = "/nginx_status"
          protocol        = "http"
          interval        = "10s"
          timeout         = "2s"
        }
      }
      resources {
        cpu    = var.cpu
        memory = var.memory
      }
    }
  }
}
