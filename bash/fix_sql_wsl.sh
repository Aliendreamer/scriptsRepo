#!/usr/bin/bash
if [ ! -f "/etc/ssl/openssl_bkp.cnf" ]; then
    sudo cp /etc/ssl/openssl.cnf /etc/ssl/openssl_bkp.cnf
fi

sudo cp /etc/ssl/openssl_bkp.cnf ./openssl.cnf

sed -i 's/\[openssl_init\]/# [openssl_init]/' ./openssl.cnf

printf "\n\n[openssl_init]\nssl_conf = ssl_sect" >>./openssl.cnf
printf "\n\n[ssl_sect]\nsystem_default = ssl_default_sect" >>./openssl.cnf
printf "\n\n[ssl_default_sect]\nMinProtocol = TLSv1.2\nCipherString = DEFAULT@SECLEVEL=0\n" >>./openssl.cnf

sudo cp ./openssl.cnf /etc/ssl/openssl.cnf

rm -rf ./openssl.cnf
