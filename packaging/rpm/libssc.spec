# SPDX-License-Identifier: Apache-2.0
# libssc built into the reatoll device kit: the Realme 6 Pro sensors
# (accelerometer, gyro, magnetometer, light, proximity) live on the ADSP
# Sensor Core; libssc exposes them so iio-sensor-proxy can serve
# auto-rotation and ambient light to the Luma shell.
Name:           libssc
Version:        0.4.4
Release:        1.luma.1%{?dist}
Summary:        Library to expose Qualcomm Sensor Core sensors to Linux
License:        GPL-3.0-or-later
URL:            https://codeberg.org/DylanVanAssche/libssc
Source0:        %{name}-%{version}.tar.gz

BuildRequires:  gcc
BuildRequires:  glib2-devel
BuildRequires:  libqmi-devel
BuildRequires:  meson
BuildRequires:  ninja-build
BuildRequires:  pkgconfig(libprotobuf-c)
BuildRequires:  qrtr-devel

Requires:       glib2
Requires:       libqmi
Requires:       protobuf-c

%description
libssc talks to the Qualcomm Sensor Core over QMI/QRTR and exposes the
sensors as a GLib library, used by iio-sensor-proxy with
-Dssc-support=enabled.

%prep
%setup -q -n libssc-%{version}

%build
%meson
%meson_build

%install
%meson_install
rm -rf %{buildroot}%{_prefix}/lib/python3*/site-packages/ssc_server*
find %{buildroot} -type f -o -type l | sed 's|^%{buildroot}||' > filelist.txt

%check
test -f %{buildroot}%{_libdir}/libssc.so
grep -q ssccli filelist.txt

%files -f filelist.txt

%changelog
* Sat Dec 05 2026 Davide Ariel Rossolato <dev@arielrossolato.gl.ch> - 0.4.4-1.luma.1
- Built into the reatoll device kit for the ADSP sensors
