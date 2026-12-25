.PHONY: clean clean_all

PROJ_DIR := $(dir $(abspath $(lastword $(MAKEFILE_LIST))))

# Main extension configuration
EXTENSION_NAME ?= $(if $(CI_EXTENSION_NAME),$(CI_EXTENSION_NAME),dggal)

# Set to 1 to enable Unstable API (binaries will only work on TARGET_DUCKDB_VERSION, forwards compatibility will be broken)
# WARNING: When set to 1, the duckdb_extension.h from the TARGET_DUCKDB_VERSION must be used, using any other version of
#          the header is unsafe.
USE_UNSTABLE_C_API=0

# The DuckDB version to target
TARGET_DUCKDB_VERSION=v1.2.0

all: configure release

# Include makefiles from DuckDB
include extension-ci-tools/makefiles/c_api_extensions/base.Makefile
include extension-ci-tools/makefiles/c_api_extensions/c_cpp.Makefile

TEST_RUNNER_DEBUG := $(subst --test-dir test/sql,--test-dir test/sql/$(EXTENSION_NAME),$(TEST_RUNNER_DEBUG))
TEST_RUNNER_RELEASE := $(subst --test-dir test/sql,--test-dir test/sql/$(EXTENSION_NAME),$(TEST_RUNNER_RELEASE))

configure: venv platform extension_version

debug: build_extension_library_debug build_extension_with_metadata_debug
ifndef CI_EXTENSION_NAME
ifeq ($(origin EXTENSION_NAME),file)
	$(MAKE) EXTENSION_NAME=dggal_store build_extension_library_debug build_extension_with_metadata_debug
endif
endif

release: build_extension_library_release build_extension_with_metadata_release
ifndef CI_EXTENSION_NAME
ifeq ($(origin EXTENSION_NAME),file)
	$(MAKE) EXTENSION_NAME=dggal_store build_extension_library_release build_extension_with_metadata_release
endif
endif

test: test_debug
test_debug: test_extension_debug
test_release: test_extension_release

clean: clean_build clean_cmake
clean_all: clean clean_configure
