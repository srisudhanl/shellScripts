#!/bin/bash
set -e

DEFAULT_DB="datadb"
DEFAULT_CONNECTION_STRING="mongodb://fleettrack:jEksdijsjk382p0krjk3jk3qDkis@db.gpstrack.in:27017/datadb?authSource=datadb"
DEFAULT_CONTAINER_NAME="mongodb"
DEFAULT_DUMP_DIR="/tmp/mongo_dumps"

read -p "Enter MongoDB connection string (or press Enter for default): " CONNECTION_STRING
CONNECTION_STRING=${CONNECTION_STRING:-$DEFAULT_CONNECTION_STRING}

read -p "Enter database name (or press Enter for default 'datadb'): " DB_NAME
DB_NAME=${DB_NAME:-$DEFAULT_DB}

read -p "Enter container name (or press Enter for default 'mongodb'): " CONTAINER_NAME
CONTAINER_NAME=${CONTAINER_NAME:-$DEFAULT_CONTAINER_NAME}

while [ -z "$COLLECTION_NAME" ]; do
    read -p "Enter collection name to dump (required): " COLLECTION_NAME
    if [ -z "$COLLECTION_NAME" ]; then
        echo "Collection name cannot be empty. Please try again."
    fi
done

read -p "Enter output directory inside container (or press Enter for default '/tmp/mongo_dumps'): " DUMP_DIR
DUMP_DIR=${DUMP_DIR:-$DEFAULT_DUMP_DIR}

echo "Starting dump of collection '$COLLECTION_NAME' from database '$DB_NAME'..."

if ! docker ps -a | grep -q "$CONTAINER_NAME"; then
    echo "Error: Container '$CONTAINER_NAME' does not exist."
    exit 1
fi

docker exec $CONTAINER_NAME mkdir -p $DUMP_DIR

docker exec $CONTAINER_NAME mongodump \
  --uri "$CONNECTION_STRING" \
  --collection "$COLLECTION_NAME" \
  --out "$DUMP_DIR"

docker exec $CONTAINER_NAME ls -la "$DUMP_DIR/$DB_NAME"

echo "Dump of '$COLLECTION_NAME' completed successfully and stored in container at $DUMP_DIR/$DB_NAME"
