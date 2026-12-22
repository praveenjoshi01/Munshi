#!/bin/bash
echo "$@" >> "$STUB_LOG.args"
exec python3 "$(dirname "$0")/stub.py" "$@"
