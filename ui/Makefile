PKG_CONFIG ?= pkg-config
CXX ?= g++
PREFIX ?= /usr/local
BINDIR ?= $(PREFIX)/bin

QT_CFLAGS := $(shell $(PKG_CONFIG) --cflags Qt6Widgets)
QT_LIBS := $(shell $(PKG_CONFIG) --libs Qt6Widgets)

all: yap-ui

yap-ui: main.cpp
	$(PKG_CONFIG) --exists Qt6Widgets
	$(CXX) -std=c++17 -fPIC $(CPPFLAGS) $(CXXFLAGS) $(QT_CFLAGS) main.cpp -o yap-ui $(LDFLAGS) $(QT_LIBS)

install: yap-ui
	install -Dm755 yap-ui $(DESTDIR)$(BINDIR)/yap-ui
	install -Dm644 yap.desktop "$(DESTDIR)$(PREFIX)/share/applications/yap.desktop"
	install -d "$(DESTDIR)$(PREFIX)/share/icons/hicolor/64x64/apps"
	QT_QPA_PLATFORM=offscreen ./yap-ui --export-icon "$(DESTDIR)$(PREFIX)/share/icons/hicolor/64x64/apps/yap.png"

clean:
	rm -f yap-ui

.PHONY: all install clean
