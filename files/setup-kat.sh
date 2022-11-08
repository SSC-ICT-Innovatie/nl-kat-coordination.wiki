#!/bin/bash -e

apt install -y default-jre-headless wget postgresql rabbitmq-server sudo

echo "Securing RabbitMQ"
systemctl stop rabbitmq-server
epmd -kill

cat > /etc/rabbitmq/rabbitmq-env.conf << EOF
export ERL_EPMD_ADDRESS=127.0.0.1
export NODENAME=rabbit@localhost
EOF

cat > /etc/rabbitmq/rabbitmq.conf << EOF
listeners.tcp.local = 127.0.0.1:5672
listeners.tcp.local6 = ::1:5672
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

/usr/share/kat-octopoes/scripts/setup-xtdb.sh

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

