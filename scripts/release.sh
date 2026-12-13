#!/bin/sh
set -eu

cd "$(dirname "$0")/.."

moon publish
(cd js && vp pm publish --access public)
(cd vite && vp pm publish --access public)
