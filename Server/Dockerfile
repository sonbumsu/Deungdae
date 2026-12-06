# 등대 서버 이미지
#   docker build -t lighthouse-server Server
#   docker run -p 8080:8080 -e DATABASE_URL=... -e ADMIN_TOKEN=... -e AUTO_MIGRATE=true lighthouse-server

# ---- 빌드 ----
FROM swift:6.4-noble AS build
WORKDIR /build

# 의존성만 먼저 받아 두면 소스만 바뀔 때 이 단계를 캐시로 건너뛴다.
COPY Package.swift Package.resolved ./
RUN swift package resolve --skip-update

COPY Sources ./Sources
COPY Tests ./Tests
RUN swift build -c release --product App --static-swift-stdlib -Xlinker -s \
    && mkdir /staging \
    && cp "$(swift build -c release --show-bin-path)/App" /staging/

# ---- 실행 ----
FROM ubuntu:noble
RUN apt-get update \
    && apt-get install -y --no-install-recommends ca-certificates tzdata libjemalloc2 \
    && rm -rf /var/lib/apt/lists/*
RUN useradd --user-group --create-home --system --skel /dev/null --home-dir /app vapor
WORKDIR /app
COPY --from=build --chown=vapor:vapor /staging /app
USER vapor:vapor

ENV PORT=8080
EXPOSE 8080
ENTRYPOINT ["./App"]
CMD ["serve", "--env", "production"]
