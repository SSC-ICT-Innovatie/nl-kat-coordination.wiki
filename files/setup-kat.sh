#!/bin/bash -e

XTDB_VERSION=1.21.0
XTDB_DATA_DIR=/var/lib/xtdb

/usr/sbin/adduser --system --home /opt/xtdb --no-create-home --group xtdb

apt install -y default-jre-headless wget postgresql rabbitmq-server

echo "Securing RabbitMQ"
systemctl stop rabbitmq-server
epmd -kill

cat > /etc/rabbitmq/rabbitmq-env.conf << EOF
export ERL_EPMD_ADDRESS=127.0.0.1
EOF

cat > /etc/rabbitmq/rabbitmq.conf << EOF
listeners.tcp.local = 127.0.0.1:5672
EOF

cat > /etc/rabbitmq/advanced.config << EOF
[
    {kernel,[
        {inet_dist_use_interface,{127,0,0,1}}
    ]}
].
EOF

systemctl start rabbitmq-server

echo -e "Setting up rocky\n"
db_out=$(sudo -u postgres psql --tuples-only -P format=unaligned -c "SELECT datname FROM pg_database WHERE datname='rocky_db';")
if [ -n "$db_out" -a -z "$(grep ROCKY_DB_PASSWORD /etc/kat/rocky.conf | awk -F'=' '{ print $2}')" ]; then
    echo -e '\n\n\tRocky db exists, but password unknown. Please configure ROCKY_DB_PASSWORD in /etc/kat/rocky.conf and then run `rocky-cli migrate`.\n\n'
elif [ -z "$db_out" ]; then
    db_pass=$(tr -dc A-Za-z0-9 < /dev/urandom | head -c 20)
    sudo -u postgres createdb rocky_db
    sudo -u postgres psql -c "CREATE USER rocky WITH ENCRYPTED PASSWORD '${db_pass}';"
    # TODO: safe permissions by default
    sudo -u postgres psql -c 'GRANT ALL ON DATABASE rocky_db TO rocky;'

    sed -i "s/ROCKY_DB_PASSWORD=.*\$/ROCKY_DB_PASSWORD=${db_pass}/" /etc/kat/rocky.conf

    rocky-cli migrate
    rocky-cli loaddata /usr/share/kat-rocky/OOI_database_seed.json
fi

rocky-cli createsuperuser
rocky-cli setup_dev_account

echo -e "Setting up bytes"
db_out=$(sudo -u postgres psql --tuples-only -P format=unaligned -c "SELECT datname FROM pg_database WHERE datname='bytes_db';")
if [ -n "$db_out" -a -z "$(grep BYTES_DB_URI /etc/kat/bytes.conf | awk -F'=' '{ print $2}')" ]; then
    echo -e '\n\n\tBytes db exists, but password unknown. Please configure BYTES_DB_URI in /etc/kat/bytes.conf.\n\n'
elif [ -z "$db_out" ]; then
    db_pass=$(tr -dc A-Za-z0-9 < /dev/urandom | head -c 20)
    sudo -u postgres createdb bytes_db
    sudo -u postgres psql -c "CREATE USER bytes WITH ENCRYPTED PASSWORD '${db_pass}';"
    # TODO: safe permissions by default
    sudo -u postgres psql -c 'GRANT ALL ON DATABASE bytes_db TO bytes;'

    db_uri="postgresql://bytes:${db_pass}@localhost/bytes_db"
    sed -i "s|BYTES_DB_URI=.*\$|BYTES_DB_URI=${db_uri}|" /etc/kat/bytes.conf

    sudo -u kat update-bytes-db
fi

echo -e "Setting up boefjes"
db_out=$(sudo -u postgres psql --tuples-only -P format=unaligned -c "SELECT datname FROM pg_database WHERE datname='katalogus_db';")
if [ -n "$db_out" -a -z "$(grep KATALOGUS_DB_URI /etc/kat/boefjes.conf | awk -F'=' '{ print $2}')" ]; then
    echo -e '\n\n\tKatalogus db exists, but password unknown. Please configure KATALOGUS_DB_URI in /etc/kat/boefjes.conf.\n\n'
elif [ -z "$db_out" ]; then
    db_pass=$(tr -dc A-Za-z0-9 < /dev/urandom | head -c 20)
    sudo -u postgres createdb katalogus_db
    sudo -u postgres psql -c "CREATE USER katalogus WITH ENCRYPTED PASSWORD '${db_pass}';" > /dev/null
    # TODO: safe permissions by default
    sudo -u postgres psql -c 'GRANT ALL ON DATABASE katalogus_db TO katalogus;' > /dev/null

    db_uri="postgresql://katalogus:${db_pass}@localhost/katalogus_db"
    sed -i "s|KATALOGUS_DB_URI=.*\$|KATALOGUS_DB_URI=${db_uri}|" /etc/kat/boefjes.conf

    sudo -u kat update-katalogus-db
fi



if [ ! -d /opt/xtdb ]; then
    mkdir /opt/xtdb
    chown root:xtdb /opt/xtdb
    chmod 750 /opt/xtdb
fi

wget -O /opt/xtdb/xtdb-standalone-rocksdb.jar https://github.com/xtdb/xtdb/releases/download/${XTDB_VERSION}/xtdb-standalone-rocksdb.jar

if [ ! -d /etc/xtdb ]; then
    mkdir /etc/xtdb
    chown root:xtdb /etc/xtdb
    chmod 750 /etc/xtdb
fi

if [ ! -d ${XTDB_DATA_DIR} ]; then
    mkdir ${XTDB_DATA_DIR}
    chown xtdb:xtdb ${XTDB_DATA_DIR}
    chmod 750 ${XTDB_DATA_DIR}
fi

if [ ! -f /etc/xtdb/xtdb_default.json ]; then
    cat > /etc/xtdb/xtdb_default.json << EOF
{
    "xtdb.http-server/server": {
        "jetty-opts": {
            "host": "localhost"
        },
        "port": 3000
    },
    "xtdb.rocksdb/block-cache": {
        "xtdb/module": "xtdb.rocksdb/->lru-block-cache",
        "cache-size": 134217728
    },
    "xtdb/tx-log": {
        "kv-store": {
        "xtdb/module": "xtdb.rocksdb/->kv-store",
        "block-cache": "xtdb.rocksdb/block-cache",
        "db-dir": "${XTDB_DATA_DIR}/default_tx-log"
        }
    },
    "xtdb/document-store": {
        "kv-store": {
        "xtdb/module": "xtdb.rocksdb/->kv-store",
        "block-cache": "xtdb.rocksdb/block-cache",
        "db-dir": "${XTDB_DATA_DIR}/default_documents"
        }
    },
    "xtdb/index-store": {
        "kv-store": {
        "xtdb/module": "xtdb.rocksdb/->kv-store",
        "block-cache": "xtdb.rocksdb/block-cache",
        "db-dir": "${XTDB_DATA_DIR}/default_indexes"
        }
    }
}

EOF

    chown xtdb:xtdb /etc/xtdb/xtdb_default.json
    chmod 640 /etc/xtdb/xtdb_default.json
fi

if [ ! -f /usr/lib/systemd/system/xtdb@.service ]; then
cat > /usr/lib/systemd/system/xtdb@.service << EOF
[Unit]
Description=XTDB standalone for client %I
After=network-online.target

[Service]
Type=simple
User=xtdb
Group=xtdb
WorkingDirectory=/opt/xtdb
Environment="MALLOC_ARENA_MAX=2"
ExecStart=/usr/bin/java -jar /opt/xtdb/xtdb-standalone-rocksdb.jar -f /etc/xtdb/xtdb_%i.json

[Install]
WantedBy=multi-user.target

EOF

    chmod 750 /usr/lib/systemd/system/xtdb@.service
    systemctl enable --now xtdb@default.service
fi

echo -e "Configuring bytes credentials"
sed -i "s/BYTES_PASSWORD= *\$/BYTES_PASSWORD=$(grep BYTES_PASSWORD /etc/kat/bytes.conf | awk -F'=' '{ print $2 }')/" /etc/kat/*.conf

echo -e "Configuring rabbitmq"
if [ -z "$(rabbitmqctl list_vhosts | grep '^kat$')" ]; then
    rabbitmq_pass=$(tr -dc A-Za-z0-9 < /dev/urandom | head -c 20)
    rabbitmqctl add_vhost kat
    rabbitmqctl add_user kat ${rabbitmq_pass}
    rabbitmqctl set_permissions -p "kat" "kat" ".*" ".*" ".*"
    sed -i "s|QUEUE_URI= *\$|QUEUE_URI=amqp://kat:${rabbitmq_pass}@localhost:5672/kat|" /etc/kat/*.conf
    sed -i "s|SCHEDULER_RABBITMQ_DSN= *\$|SCHEDULER_RABBITMQ_DSN=amqp://kat:${rabbitmq_pass}@localhost:5672/kat|" /etc/kat/mula.conf
    sed -i "s|SCHEDULER_DSP_BROKER_URL= *\$|SCHEDULER_DSP_BROKER_URL=amqp://kat:${rabbitmq_pass}@localhost:5672/kat|" /etc/kat/mula.conf
fi

echo -e "Setup complete! To start OpenKAT, run the following:"
echo -e "\tsystemctl restart kat-rocky kat-mula kat-bytes kat-boefjes kat-normalizers kat-katalogus kat-keiko kat-octopoes kat-octopoes-worker"

