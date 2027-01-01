.PHONY: all check test lint app dmg bench selftest verify clean

BLOOD_ENV := PATH="$(HOME)/.local/bin:$(HOME)/.blood/bin:/usr/bin:/bin:/usr/sbin:/sbin"

all: app

check:
	$(BLOOD_ENV) blood check

test:
	$(BLOOD_ENV) BLOOD_NO_VERDICT_CACHE=1 blood test --release --engine native

lint:
	$(BLOOD_ENV) blood lint
	$(BLOOD_ENV) bandage
	$(BLOOD_ENV) bandage complexity

app:
	./scripts/build-app.sh

dmg: app
	./scripts/package-dmg.sh

selftest: app
	./build/Specular.app/Contents/MacOS/Specular --self-test

verify:
	./scripts/ci-check.sh
	./scripts/verify-coverage.sh

bench: app
	./benchmarks/run-benchmark.sh

clean:
	rm -rf build
