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

read -p "Enter container name where we need to execute restore function (or press Enter for default): " CONTAINER_NAME
CONTAINER_NAME=${CONTAINER_NAME:-${DEFAULT_CONTAINER_NAME}}

while [ -z "$TARGET_COLLECTION" ]; do
    read -p "Enter target collection name to restore to (required): " TARGET_COLLECTION
    if [ -z "$TARGET_COLLECTION" ]; then
        echo "Target collection name cannot be empty. Please try again."
    fi
done

while [ -z "$SOURCE_COLLECTION" ]; do
    read -p "Enter source collection name from the dump (required): " SOURCE_COLLECTION
    if [ -z "$SOURCE_COLLECTION" ]; then
        echo "Source collection name cannot be empty. Please try again."
    fi
done

read -p "Enter dump directory inside container (or press Enter for default '/tmp/mongo_dumps'): " DUMP_DIR
DUMP_DIR=${DUMP_DIR:-$DEFAULT_DUMP_DIR}

echo "Checking if dump file exists..."
if ! docker exec $CONTAINER_NAME test -f "$DUMP_DIR/$DB_NAME/$SOURCE_COLLECTION.bson"; then
    echo "Error: Dump file $DUMP_DIR/$DB_NAME/$SOURCE_COLLECTION.bson not found in container."
    exit 1
fi

echo "Starting restore of '$SOURCE_COLLECTION' to collection '$TARGET_COLLECTION'..."

docker exec $CONTAINER_NAME mongorestore \
  --uri "$CONNECTION_STRING" \
  --db "$DB_NAME" \
  --collection "$TARGET_COLLECTION" \
  "$DUMP_DIR/$DB_NAME/$SOURCE_COLLECTION.bson"

echo "Restored $SOURCE_COLLECTION to $TARGET_COLLECTION successfully"
