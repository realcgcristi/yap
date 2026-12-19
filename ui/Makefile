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

clean:
	rm -f yap-ui

.PHONY: all install clean
