# The compiler of upstream PR CI (cubridci/cubridci:develop, CentOS 6.10): devtoolset-8,
# "GCC: (GNU) 8.3.1 20190311 (Red Hat 8.3.1-3)", with its binutils 2.30-55.el6.2. nixpkgs never had
# this Red Hat build, so the exact el6 RPMs are unpacked here and run against the host glibc and
# libstdc++, as in the CI image. cc1/cc1plus/lto1 need el6's libgmp.so.3 and libmpfr.so.1, shipped
# alongside in compat-lib/. The gcc driver is relocatable, so it finds its own libexec, as and ld.
# The code compiles and links against the image's el6 glibc 2.12 too: sysroot/ holds its glibc,
# kernel headers, libgcc and libstdc++ RPMs, and gcc/g++/cpp are wrappers adding --sysroot, so the
# 3rdparty autoconf builds get it as well. A host glibc 2.28 build binds other symbol versions
# (memcpy@GLIBC_2.14 instead of the image's memcpy@GLIBC_2.2.5) and compiles other header code.
# Build: just ci-gcc   (GC root .git_ignored_dir/ci-gcc; the build recipes compile with it)
let
  nixpkgs = builtins.fetchTarball {
    url = "https://github.com/NixOS/nixpkgs/archive/c7def046b9a883d46974757852106483d741586f.tar.gz";
    sha256 = "0vplppav4izj2462i00a3vd0nbvaj6dbp4m582ndfhhnf8688579";
  };
  pkgs = import nixpkgs {
    config = { };
    overlays = [ ];
  };
  rpm = dir: file: sha256: pkgs.fetchurl {
    name = file;
    url = "https://vault.centos.org/6.10/${dir}/x86_64/${if dir == "sclo" then "rh/Packages/d/" else "Packages/"}${file}";
    inherit sha256;
  };
  rpms = [
    (rpm "sclo" "devtoolset-8-gcc-8.3.1-3.2.el6.x86_64.rpm" "1gisdbf19r0q24ycyqpix91adjrh2zilhgh67bw01cs2v0x2xq9q")
    (rpm "sclo" "devtoolset-8-gcc-c++-8.3.1-3.2.el6.x86_64.rpm" "018i9zg8267dpc66hn2nh0mfacd7vilr2v0k0g63xwx6b8bkjbnj")
    (rpm "sclo" "devtoolset-8-libstdc++-devel-8.3.1-3.2.el6.x86_64.rpm" "068ksvsgid51dh8y75rwm3x6z97hcg2zrjyz2w0g8dsbvrjs9w79")
    (rpm "sclo" "devtoolset-8-binutils-2.30-55.el6.2.x86_64.rpm" "1vpqfcdhh1yr2qkk0xrx3zcn6jpzhq9pl0cjnsiv4kqp79fhf6hx")
    (rpm "os" "gmp-4.3.1-13.el6.x86_64.rpm" "0glaqbgll7awfh34h5x54jp47v9z7b69vg7fiyrpj7lixbc5ppq1")
    (rpm "os" "mpfr-2.4.1-6.el6.x86_64.rpm" "1x4wf0sacma04rjwpyn9ndaqa3gm3sq2c5zb1d5880zaq4xwxli0")
    # sys/sdt.h for ENABLE_SYSTEMTAP, found in the compiler's own usr/include as in the image
    (rpm "sclo" "devtoolset-8-systemtap-sdt-devel-3.3-1.el6.x86_64.rpm" "01yfw0d5m8yl1algikisaai89rw082sr2n84nzgcgjb2avrnj015")
    # nlist.h for src/base/dynamic_load.h
    (rpm "sclo" "devtoolset-8-elfutils-libelf-devel-0.176-1.el6.x86_64.rpm" "0va9las0ir54m8bf2yw24a7qyf41cgciqm8j0wd12pign0qasnr2")
  ];
  # The versions installed in cubridci/cubridci:develop (rpm -q there).
  sysrootRpms = [
    (rpm "updates" "glibc-2.12-1.212.el6_10.3.x86_64.rpm" "0l7wiv5lm1z46xaw1sc0p2lr38p5d0hjl9dflajkh2c7inxci0q3")
    (rpm "updates" "glibc-devel-2.12-1.212.el6_10.3.x86_64.rpm" "0s611l4iv608h9lmn4lpvav2jc7vvvp84riw0p5ld1y04dsqvh99")
    (rpm "updates" "glibc-headers-2.12-1.212.el6_10.3.x86_64.rpm" "0ggr4hdjzjbsxxrcqsw1dch2cp2fv81v6rd2gfv47fh192b78cin")
    (rpm "updates" "kernel-headers-2.6.32-754.35.1.el6.x86_64.rpm" "0nv5x0mfxi1zf8bylhsysxxddr2zhcnqd9gxs2z49whwkp2d0h0f")
    (rpm "os" "libgcc-4.4.7-23.el6.x86_64.rpm" "1jzfb8gil95qzia8wdhsbg8i3ncb9jhdbb7dm83is408pr7d2cjy")
    (rpm "os" "libstdc++-4.4.7-23.el6.x86_64.rpm" "0bp9fznn22gs4cxa9gnsijykhbc1smh8ppjq4ql2yd42nrs85yks")
    # the image's flex and the FlexLexer.h of src/loaddb/load_scanner.hpp; bin/flex goes into usr/bin
    (rpm "os" "flex-2.5.35-9.el6.x86_64.rpm" "10asjarlvr3f0iq0c6swd440cyx3nmxgjslq1sqb3g2byw5m81gj")
    # curses.h for src/base/porting.c
    (rpm "os" "ncurses-devel-5.7-4.20090207.el6.x86_64.rpm" "0wzpzgm9kj9n9a04ws3x0p7j6h4qff6f5wld6d2m7qhmcwm3046r")
    (rpm "os" "ncurses-libs-5.7-4.20090207.el6.x86_64.rpm" "0mprdkzid0vvr3q3vwapfq25xz7xzr84ggkyg1lmancw2d71gdc8")
  ];
in
pkgs.runCommand "devtoolset-8-gcc-8.3.1-3.2.el6" {
  nativeBuildInputs = [ pkgs.libarchive pkgs.patchelf pkgs.file ];
} ''
  mkdir -p unpack $out/compat-lib
  for r in ${toString rpms}; do bsdtar -xf $r -C unpack; done
  mv unpack/opt/rh/devtoolset-8/root/usr $out/usr
  cp -P unpack/usr/lib64/libgmp.so.3* unpack/usr/lib64/libmpfr.so.1* $out/compat-lib/
  # The RPM's bin/ld is a copy of gold; the image's alternatives point ld at ld.bfd.
  ln -sf ld.bfd $out/usr/bin/ld
  # Keep the el6 interpreter path (/lib64/ld-linux-x86-64.so.2, the host's); only point the
  # library search at this tree instead of /opt/rh/devtoolset-8 and the el6 /usr/lib64.
  for f in $(find $out/usr/bin $out/usr/libexec $out/usr/lib64 -type f); do
    file -b "$f" | grep -q '^ELF 64-bit' || continue
    if patchelf --print-rpath "$f" 2>/dev/null | grep -q . ||
       patchelf --print-needed "$f" 2>/dev/null | grep -q -E '^lib(gmp|mpfr)\.so'; then
      patchelf --set-rpath $out/usr/lib64:$out/compat-lib "$f"
    fi
  done
  rm $out/usr/bin/dtrace   # el6 python2 script; the host's dtrace generates probes.h/probes.o
  mkdir -p sys $out/sysroot/lib $out/sysroot/usr/lib   # gcc searches lib/../lib64 and usr/lib/../lib64
  for r in ${toString sysrootRpms}; do bsdtar -xf $r -C sys; done
  mv sys/usr/bin/flex $out/usr/bin/flex   # el6 binary on the host glibc, like the compiler
  mv sys/lib64 $out/sysroot/lib64
  mv sys/usr/lib64 sys/usr/include $out/sysroot/usr/
  # ld prefixes absolute paths of a script inside the sysroot only; these two sit beside libgcc.a.
  sed -i 's|( /|( =/|' $out/usr/lib/gcc/x86_64-redhat-linux/8/libgcc_s.so $out/usr/lib/gcc/x86_64-redhat-linux/8/libstdc++.so
  # Wrap every compiler driver; the real one stays in usr/bin so it still finds libexec, as and ld.
  for n in gcc g++ c++ cpp x86_64-redhat-linux-gcc x86_64-redhat-linux-gcc-8 x86_64-redhat-linux-g++ x86_64-redhat-linux-c++; do
    [ -L $out/usr/bin/$n ] && continue
    mv $out/usr/bin/$n $out/usr/bin/.$n-real
    printf '#!/bin/sh\nexec %s --sysroot=%s "$@"\n' $out/usr/bin/.$n-real $out/sysroot > $out/usr/bin/$n
    chmod +x $out/usr/bin/$n
  done
''
