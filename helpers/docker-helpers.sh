# Container engine helpers for Nomarchy package build system

container_engine_supported() {
  [[ "$CONTAINER_ENGINE" == "docker" || "$CONTAINER_ENGINE" == "podman" ]]
}

if [[ -z "${CONTAINER_ENGINE:-}" ]]; then
  for engine in docker podman; do
    if command -v "$engine" >/dev/null 2>&1 && "$engine" info >/dev/null 2>&1; then
      CONTAINER_ENGINE="$engine"
      break
    fi
  done
fi
export CONTAINER_ENGINE

# Rootless Podman otherwise maps the image's builder uid 1000 to a subordinate
# host uid. keep-id makes files written through bind mounts belong to the user
# who invoked the build.
CONTAINER_RUN_ARGS=()
if [[ "$CONTAINER_ENGINE" == "podman" ]]; then
  CONTAINER_RUN_ARGS+=("--userns=keep-id:uid=1000,gid=1000")
fi

check_engine() {
  if [[ -n "$CONTAINER_ENGINE" ]] && ! container_engine_supported; then
    print_error "Unsupported CONTAINER_ENGINE: $CONTAINER_ENGINE (use docker or podman)"
    exit 1
  fi

  if [[ -z "$CONTAINER_ENGINE" ]]; then
    print_error "No working container engine found (tried Docker, then Podman)"
    if command -v docker >/dev/null 2>&1; then
      print_warning "Docker is installed but unavailable. Start it with: sudo systemctl start docker"
    elif command -v podman >/dev/null 2>&1; then
      print_warning "Podman is installed but 'podman info' failed"
    else
      print_warning "Install Docker or Podman"
    fi
    exit 1
  fi

  if ! command -v "$CONTAINER_ENGINE" >/dev/null 2>&1; then
    print_error "$CONTAINER_ENGINE is not installed"
    exit 1
  fi

  if ! "$CONTAINER_ENGINE" info >/dev/null 2>&1; then
    if [[ "$CONTAINER_ENGINE" == "docker" ]]; then
      print_error "Docker daemon is not running or is not accessible"
      print_warning "Start Docker with: sudo systemctl start docker"
    else
      print_error "Podman is not available to the current user"
    fi
    exit 1
  fi
}

build_docker_image() {
  local build_dir="$1"
  local arch="${2:-x86_64}"
  local mirror="${3:-edge}"
  local platform=""
  local image_tag="nomarchy-pkg-builder:latest-$arch-$mirror"

  case "$arch" in
    x86_64) platform="linux/amd64" ;;
    *)
      print_error "Unsupported architecture: $arch"
      exit 1
      ;;
  esac

  print_info "Building container image for $arch ($platform) using $mirror mirror..."

  if [[ "$CONTAINER_ENGINE" == "docker" ]]; then
    "$CONTAINER_ENGINE" buildx build \
      --platform "$platform" \
      --build-arg MIRROR="$mirror" \
      --load \
      -t "$image_tag" \
      -f "$build_dir/Dockerfile" \
      "$build_dir"
  else
    "$CONTAINER_ENGINE" build \
      --platform "$platform" \
      --build-arg MIRROR="$mirror" \
      -t "$image_tag" \
      -f "$build_dir/Dockerfile" \
      "$build_dir"
  fi
}

get_platform_arg() {
  local arch="$1"
  case "$arch" in
    x86_64) echo "--platform=linux/amd64" ;;
    *) return 1 ;;
  esac
}

make_dir_writable() {
  local dir="$1"
  if (( EUID == 0 )); then
    chmod -R 777 "$dir"
  else
    # chown can succeed on part of the tree and fail on the rest (files a
    # previous container left behind as another uid); the old `|| chmod`
    # fallback only ran when chown failed outright, leaving those files
    # unwritable. Always follow with chmod so the whole tree is usable.
    sudo chown -R "$(id -u):$(id -g)" "$dir" 2>/dev/null || true
    chmod -R 777 "$dir"
  fi
}
