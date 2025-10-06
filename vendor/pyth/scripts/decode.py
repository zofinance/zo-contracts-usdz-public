#! /usr/bin/env python3

import sys
import json

def main():
    if len(sys.argv) != 2:
        print("Usage: python decode.py <price_info_object_id>")
        sys.exit(1)

    price_info_object_ids = json.loads(sys.argv[1])
    print("0x" + bytes(price_info_object_ids).hex())


if __name__ == "__main__":
    main()
