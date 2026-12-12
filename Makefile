PHASE ?= 0

.PHONY: build install verify probe test all

build:
	Scripts/build.sh

install:
	Scripts/install.sh

probe:
	Scripts/probe-build.sh

test:
	swift test -Xswiftc -plugin-path -Xswiftc /Library/Developer/CommandLineTools/usr/lib/swift/host/plugins/testing

verify:
	Scripts/verify.sh $(PHASE)

all: build install verify
