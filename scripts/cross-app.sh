#!/bin/sh
# Cross-compile a Cheip app that runs as its own program (apps/NAME) for the
# Lumia (armv7 musl, Cortex-A7 NEON). Usage: cross-app.sh SYSROOT NAME OUT
set -e
SYSROOT=$(readlink -f "$1"); NAME=$2; OUT=$(realpath -m "$3")
T=armv7-alpine-linux-musleabihf
# CPU/FPU can be overridden for other devices (e.g. Cortex-A9 needs
# neon-vfpv3, the Lumia A7 binary SIGILLs there on VFPv4 code).
ARM_CPU="${CHEIP_ARM_CPU:-cortex-a7}"
ARM_FPU="${CHEIP_ARM_FPU:-neon-vfpv4}"
# Our triple wins: cc-rs adds --target=arm-unknown-..., which clang can't
# match with the Alpine gcc install (no C++ headers)
for c in clang clang++; do
	o=/tmp/cc-armv7; [ $c = clang++ ] && o=/tmp/cxx-armv7
	cat > $o <<EOF
#!/bin/sh
for a do shift; case "\$a" in --target=*|-march=*|-mfpu=*) ;; *) set -- "\$@" "\$a" ;; esac; done
exec $c --target=$T --sysroot=$SYSROOT -mcpu=$ARM_CPU -mfpu=$ARM_FPU -mfloat-abi=hard -fuse-ld=lld "\$@"
EOF
	chmod +x $o
done
export CC_armv7_unknown_linux_musleabihf=/tmp/cc-armv7
export CXX_armv7_unknown_linux_musleabihf=/tmp/cxx-armv7
export AR_armv7_unknown_linux_musleabihf=llvm-ar
export CARGO_TARGET_ARMV7_UNKNOWN_LINUX_MUSLEABIHF_LINKER=/tmp/cc-armv7
export RUSTFLAGS="${CHEIP_RUSTFLAGS:--C target-feature=-crt-static -C target-cpu=$ARM_CPU -C target-feature=+neon,+vfp4}"
export CARGO_PROFILE_RELEASE_STRIP=false
export PKG_CONFIG_ALLOW_CROSS=1 PKG_CONFIG_SYSROOT_DIR=$SYSROOT
export PKG_CONFIG_LIBDIR=$SYSROOT/usr/lib/pkgconfig:$SYSROOT/usr/share/pkgconfig
# skia-bindings: the wrappers already carry target and sysroot
export SDKTARGETSYSROOT=$SYSROOT
export BINDGEN_EXTRA_CLANG_ARGS="--target=$T --sysroot=$SYSROOT"
cd "$(dirname "$0")/../apps/$NAME"
cargo build --release --target armv7-unknown-linux-musleabihf
B=$(ls target/armv7-unknown-linux-musleabihf/release/cheip-* | grep -v '\.d$' | head -n 1)
cp "$B" "$OUT"
llvm-strip "$OUT"
file "$OUT"
