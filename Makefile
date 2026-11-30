# Minpod
#
#   make build      compile the debug app
#   make run        build and open the window
#   make test       run the test suite
#   make release    compile the optimized app
#   make app        assemble build/Minpod.app
#   make open       build the .app and open it
#   make dmg        package build/Minpod.dmg
#   make doctor     scan a connected iPod (ARGS="…" forwarded)
#   make icon       rebuild the icon (SRC=path/to/image)
#   make clean      remove build products

SWIFT := swift

.DEFAULT_GOAL := help

.PHONY: help build release test run app open dmg doctor icon clean

help:
	@printf '%s\n' \
		'make build      Compile the debug app' \
		'make run        Build and open the window' \
		'make test       Run the test suite' \
		'make release    Compile the optimized app' \
		'make app        Assemble build/Minpod.app' \
		'make open       Build the .app and open it' \
		'make dmg        Package build/Minpod.dmg' \
		'make doctor     Scan a connected iPod (ARGS="…" forwarded)' \
		'make icon       Rebuild the icon (SRC=path/to/image)' \
		'make clean      Remove build products'

build:
	$(SWIFT) build

release:
	$(SWIFT) build -c release

test:
	$(SWIFT) test

run: build
	open "$$($(SWIFT) build --show-bin-path)/Minpod"

app:
	./scripts/bundle.sh release

open: app
	open build/Minpod.app

dmg:
	./scripts/make-dmg.sh

doctor:
	$(SWIFT) run MinpodDoctor $(ARGS)

icon:
	@test -n "$(SRC)" || { echo 'usage: make icon SRC=path/to/image'; exit 1; }
	./scripts/make-icon.sh "$(SRC)"

clean:
	$(SWIFT) package clean
	rm -rf build
