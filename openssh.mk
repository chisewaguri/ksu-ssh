$(eval $(call start_package))
OPENSSH?=openssh-10.5p1

PACKAGE=openssh

ARCHIVE_NAME:=$(OPENSSH).tar.gz
#TODO: randomly select mirror?
DOWNLOAD_URL:=https://cdn.openbsd.org/pub/OpenBSD/OpenSSH/portable/$(ARCHIVE_NAME)

CFLAGS+=-I$(BUILD_DIR)/openssl/include
LDFLAGS+=-L$(BUILD_DIR)/openssl/

PACKAGE_INSTALLED_FILES:= $(BUILD_DIR)/usr/bin/ssh          \
                          $(BUILD_DIR)/usr/bin/sshd         \
                          $(BUILD_DIR)/usr/bin/sshd-session \
                          $(BUILD_DIR)/usr/bin/sshd-auth    \
                          $(BUILD_DIR)/usr/bin/sftp         \
                          $(BUILD_DIR)/usr/bin/scp          \
                          $(BUILD_DIR)/usr/bin/sftp-server  \
                          $(BUILD_DIR)/usr/bin/ssh-keygen

PACKAGE_WANT_PREPARE=true

define pkg-targets
$(BUILD_DIR)/$(PACKAGE)/stamp.configured: $(SRC_DIR)/$(PACKAGE)/stamp.prepared $(call depend-built,openssl)
	mkdir -p $(BUILD_DIR)/$(PACKAGE)
	cd "$(BUILD_DIR)/$(PACKAGE)" &&                                                          \
	PATH=$(EXTRA_PATH):$(PATH) LIBS=-lcrypto $(SRC_DIR)/$(PACKAGE)/$(OPENSSH)/configure \
	  --build x86_64-pc-linux-gnu --host $(CROSS)                                          \
	  LD="$(LD)" CC="$(CC)"                                                                \
	  CFLAGS="$(CFLAGS)" LDFLAGS="$(LDFLAGS)"                                              \
	  CPPFLAGS="$(CFLAGS) -DHAVE_ATTRIBUTE__SENTINEL__=1 -DHAVE__RES_EXTERN=1"             \
	  --disable-utmpx --disable-utmp --disable-wtmp --disable-wtmpx                        \
	  --sysconfdir=/data/ssh --with-pid-dir=/data/ssh                                      \
	  --bindir=/data/adb/ssh/bin                                                           \
	  --libexecdir=/data/adb/ssh/usr/libexec/ssh-core                                      \
	  --with-maildir=/var/mail                                                             \
	  --with-default-path="/system/bin:/system/xbin:/system/sbin:/data/adb/ssh/bin:/data/adb/ksu/bin:/data/adb/ap/bin"      \
	  --with-superuser-path="/system/bin:/system/xbin:/system/sbin:/data/adb/ssh/bin:/data/adb/ksu/bin:/data/adb/ap/bin"   \
	  --with-privsep-user=root --with-privsep-path=/
	sed -i -e 's:/\* #undef HAVE_MBLEN \*/:#define HAVE_MBLEN 1:'                          \
	       -e 's:/\* #undef HAVE_ENDGRENT \*/:#define HAVE_ENDGRENT 1:'                    \
	       -e 's:/\* #undef HAVE_BZERO \*/:#define HAVE_BZERO 1:'                          \
	       -e 's:/\* #undef HAVE_SHADOW_H \*/:#define HAVE_SHADOW_H 1:'                    \
	       -e 's:/\* #undef HAVE_GETSPNAM \*/:#define HAVE_GETSPNAM 1:'                    \
	       -e 's:/\* #undef USE_SHADOW \*/:#define USE_SHADOW 1:'                          \
	       -e 's:/\* #undef HAVE_CRYPT \*/:#define HAVE_CRYPT 1:'                          \
	    $(BUILD_DIR)/$(PACKAGE)/config.h
	$(make-configured-stamp)


ifneq ($(IS_SRC_$(PACKAGE)_TARGET_PREPARED),true)
IS_SRC_$(PACKAGE)_TARGET_PREPARED:=true
$(SRC_DIR)/$(PACKAGE)/stamp.patched: $(SRC_DIR)/$(PACKAGE)/stamp.unpacked \
		$(ROOT_DIR)/patches/$(OPENSSH).patch
	rm -rf "$(SRC_DIR)/$(PACKAGE)/$(OPENSSH)"
	tar -xf "$(ARCHIVE_DIR)/$(ARCHIVE_NAME)" -C "$(SRC_DIR)/$(PACKAGE)"
	cd "$(SRC_DIR)/$(PACKAGE)/$(OPENSSH)" && patch -p1 < "$(ROOT_DIR)/patches/$(OPENSSH).patch"
	touch "$(SRC_DIR)/$(PACKAGE)/stamp.patched"

$(SRC_DIR)/$(PACKAGE)/stamp.prepared: $(SRC_DIR)/$(PACKAGE)/stamp.patched \
		$(ROOT_DIR)/overlay/openssh/android-tweaks.c \
		$(ROOT_DIR)/overlay/openssh/android-tweaks.h
	cp "$(ROOT_DIR)/overlay/openssh/android-tweaks.c" "$(SRC_DIR)/$(PACKAGE)/$(OPENSSH)/"
	cp "$(ROOT_DIR)/overlay/openssh/android-tweaks.h" "$(SRC_DIR)/$(PACKAGE)/$(OPENSSH)/"
	$(make-prepared-stamp)
endif

$(BUILD_DIR)/usr/bin/ssh: $(BUILD_DIR)/$(PACKAGE)/stamp.built
	mkdir -p $(BUILD_DIR)/usr/bin/
	cp -u "$(BUILD_DIR)/$(PACKAGE)/ssh" "$(BUILD_DIR)/usr/bin/"
	$(STRIP) "$(BUILD_DIR)/usr/bin/ssh"

$(BUILD_DIR)/usr/bin/sshd: $(BUILD_DIR)/$(PACKAGE)/stamp.built
	mkdir -p $(BUILD_DIR)/usr/bin/
	cp -u "$(BUILD_DIR)/$(PACKAGE)/sshd" "$(BUILD_DIR)/usr/bin/"
	$(STRIP) "$(BUILD_DIR)/usr/bin/sshd"

$(BUILD_DIR)/usr/bin/sshd-session: $(BUILD_DIR)/$(PACKAGE)/stamp.built
	mkdir -p $(BUILD_DIR)/usr/bin/
	cp -u "$(BUILD_DIR)/$(PACKAGE)/sshd-session" "$(BUILD_DIR)/usr/bin/"
	$(STRIP) "$(BUILD_DIR)/usr/bin/sshd-session"

$(BUILD_DIR)/usr/bin/sshd-auth: $(BUILD_DIR)/$(PACKAGE)/stamp.built
	mkdir -p $(BUILD_DIR)/usr/bin/
	cp -u "$(BUILD_DIR)/$(PACKAGE)/sshd-auth" "$(BUILD_DIR)/usr/bin/"
	$(STRIP) "$(BUILD_DIR)/usr/bin/sshd-auth"

$(BUILD_DIR)/usr/bin/sftp: $(BUILD_DIR)/$(PACKAGE)/stamp.built
	mkdir -p $(BUILD_DIR)/usr/bin/
	cp -u "$(BUILD_DIR)/$(PACKAGE)/sftp" "$(BUILD_DIR)/usr/bin/"
	$(STRIP) "$(BUILD_DIR)/usr/bin/sftp"

$(BUILD_DIR)/usr/bin/scp: $(BUILD_DIR)/$(PACKAGE)/stamp.built
	mkdir -p $(BUILD_DIR)/usr/bin/
	cp -u "$(BUILD_DIR)/$(PACKAGE)/scp" "$(BUILD_DIR)/usr/bin/"
	$(STRIP) "$(BUILD_DIR)/usr/bin/scp"

$(BUILD_DIR)/usr/bin/sftp-server: $(BUILD_DIR)/$(PACKAGE)/stamp.built
	mkdir -p $(BUILD_DIR)/usr/bin/
	cp -u "$(BUILD_DIR)/$(PACKAGE)/sftp-server" "$(BUILD_DIR)/usr/bin/"
	$(STRIP) "$(BUILD_DIR)/usr/bin/sftp-server"

$(BUILD_DIR)/usr/bin/ssh-keygen: $(BUILD_DIR)/$(PACKAGE)/stamp.built
	mkdir -p $(BUILD_DIR)/usr/bin/
	cp -u "$(BUILD_DIR)/$(PACKAGE)/ssh-keygen" "$(BUILD_DIR)/usr/bin/"
	$(STRIP) "$(BUILD_DIR)/usr/bin/ssh-keygen"

endef

$(eval $(package))
