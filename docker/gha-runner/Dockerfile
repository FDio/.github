ARG BASE_IMAGE
FROM ${BASE_IMAGE:-ghcr.io/actions/actions-runner:latest}

ENV PROD_DOCKER_BUILD=/scratch/docker-build
ENV PROD_GHA_RUNNER_DIR=${PROD_DOCKER_BUILD}/gha-runner
ENV PATH=$PATH:${PROD_GHA_RUNNER_DIR}
USER root

WORKDIR ${PROD_GHA_RUNNER_DIR}
COPY . .
ENTRYPOINT ["./gha_entrypoint.sh"]
