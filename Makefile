PREFIX ?= /usr/local
DESTDIR ?=

BINDIR := $(DESTDIR)$(PREFIX)/bin
LIBDIR := $(DESTDIR)$(PREFIX)/lib/keystone
DOCDIR := $(DESTDIR)$(PREFIX)/share/doc/keystone
MANDIR := $(DESTDIR)$(PREFIX)/share/man/man1
UNITDIR := $(DESTDIR)$(PREFIX)/lib/systemd/user

.PHONY: install uninstall test lint

install:
	install -d "$(BINDIR)" "$(LIBDIR)" "$(DOCDIR)" "$(MANDIR)" "$(UNITDIR)"
	install -m 0755 bin/keystone "$(BINDIR)/keystone"
	install -m 0644 lib/common.sh lib/config.sh lib/preflight.sh lib/updates.sh lib/maintenance.sh "$(LIBDIR)/"
	install -m 0644 config/keystone.conf.example "$(DOCDIR)/keystone.conf.example"
	install -m 0644 man/keystone.1 "$(MANDIR)/keystone.1"
	install -m 0644 systemd/keystone-check.service "$(UNITDIR)/keystone-check.service"
	sed -i "s|/usr/bin/keystone|$(PREFIX)/bin/keystone|g" "$(UNITDIR)/keystone-check.service"
	install -m 0644 systemd/keystone-check.timer "$(UNITDIR)/keystone-check.timer"

uninstall:
	rm -f "$(BINDIR)/keystone"
	rm -f "$(LIBDIR)/common.sh" "$(LIBDIR)/config.sh" "$(LIBDIR)/preflight.sh" "$(LIBDIR)/updates.sh" "$(LIBDIR)/maintenance.sh"
	rm -f "$(DOCDIR)/keystone.conf.example"
	rm -f "$(MANDIR)/keystone.1"
	rm -f "$(UNITDIR)/keystone-check.service" "$(UNITDIR)/keystone-check.timer"
	-rmdir "$(LIBDIR)" 2>/dev/null || true
	-rmdir "$(DOCDIR)" 2>/dev/null || true
	-rmdir "$(MANDIR)" 2>/dev/null || true
	-rmdir "$(UNITDIR)" 2>/dev/null || true

test:
	bash -n bin/keystone lib/*.sh tests/test_keystone.sh
	./tests/test_keystone.sh

lint:
	@command -v shellcheck >/dev/null 2>&1 || { echo "shellcheck is required for make lint" >&2; exit 1; }
	shellcheck -x bin/keystone tests/test_keystone.sh
