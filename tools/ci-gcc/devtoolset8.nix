# The compiler of upstream PR CI (cubridci/cubridci:develop, CentOS 6.10): devtoolset-8,
# "GCC: (GNU) 8.3.1 20190311 (Red Hat 8.3.1-3)", with its binutils 2.30-55.el6.2. nixpkgs never had
# this Red Hat build, so the exact el6 RPMs are unpacked here and run against the host glibc and
# libstdc++, as in the CI image. cc1/cc1plus/lto1 need el6's libgmp.so.3 and libmpfr.so.1, shipped
# alongside in compat-lib/. The gcc driver is relocatable, so it finds its own libexec, as and ld.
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
    url = "https://vault.centos.org/6.10/${dir}/x86_64/${if dir == "os" then "" else "rh/"}Packages/${if dir == "os" then "" else "d/"}${file}";
    inherit sha256;
  };
  rpms = [
    (rpm "sclo" "devtoolset-8-gcc-8.3.1-3.2.el6.x86_64.rpm" "1gisdbf19r0q24ycyqpix91adjrh2zilhgh67bw01cs2v0x2xq9q")
    (rpm "sclo" "devtoolset-8-gcc-c++-8.3.1-3.2.el6.x86_64.rpm" "018i9zg8267dpc66hn2nh0mfacd7vilr2v0k0g63xwx6b8bkjbnj")
    (rpm "sclo" "devtoolset-8-libstdc++-devel-8.3.1-3.2.el6.x86_64.rpm" "068ksvsgid51dh8y75rwm3x6z97hcg2zrjyz2w0g8dsbvrjs9w79")
    (rpm "sclo" "devtoolset-8-binutils-2.30-55.el6.2.x86_64.rpm" "1vpqfcdhh1yr2qkk0xrx3zcn6jpzhq9pl0cjnsiv4kqp79fhf6hx")
    (rpm "os" "gmp-4.3.1-13.el6.x86_64.rpm" "0glaqbgll7awfh34h5x54jp47v9z7b69vg7fiyrpj7lixbc5ppq1")
    (rpm "os" "mpfr-2.4.1-6.el6.x86_64.rpm" "1x4wf0sacma04rjwpyn9ndaqa3gm3sq2c5zb1d5880zaq4xwxli0")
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
''
