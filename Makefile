# DP855 Panel Bind
# Copyright (C) 2026 Vladislav Chuenko (b1liboba)
# SPDX-License-Identifier: GPL-3.0-or-later
# Additional terms under GPLv3 section 7 apply - see the NOTICE file.
# DP855 flasher — developer targets.
.POSIX:
.PHONY: test build clean

# Run the full self-contained test suite (no secrets, no network, no hardware).
test:
	@sh test/run.sh

# Build the Pages artifacts (index.html + bundle.tar.gz) into ./_staging.
build:
	@sh build.sh

clean:
	@rm -rf _staging
