# Third-party notices

This repository contains Kaiozen compatibility code and setup scripts. It does not distribute CrossOver, D3DMetal, Wine, Steam, or Windows game files.

## CrossOver / D3DMetal

CrossOver and its D3DMetal integration are products of CodeWeavers. Users must obtain CrossOver separately and use it under CodeWeavers' terms.

The R6 proxy in this project does not contain CodeWeavers' D3DMetal `dxgi.dll`. During installation the setup preserves the `dxgi.dll` already present in the user's own bottle as `dxgi_d3dmetal_real.dll`, then places the Kaiozen R6 proxy in front of it.

## Steam

Steam and the Steam Overlay are products of Valve Corporation. This project does not redistribute Steam. When the user chooses **Install Steam…**, the setup app downloads Valve's official Windows Steam installer at install time and opens it with CrossOver.

## Wine

CrossOver is based in part on Wine. The bottle-local bootstrap calls Wine-exported compatibility interfaces at runtime. Wine is licensed under the GNU Lesser General Public License. This project does not bundle a Wine runtime.

Wine project: https://www.winehq.org/

## Apple frameworks

The native helper uses macOS IOKit, CoreFoundation and Metal frameworks already present on the user's Mac. No Apple framework binaries are redistributed.
