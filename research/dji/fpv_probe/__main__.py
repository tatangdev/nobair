import sys

from .cli import main

if __name__ == "__main__":
    try:
        sys.exit(main())
    except KeyboardInterrupt:
        print("fpv_probe: interrupted", file=sys.stderr)
        sys.exit(130)
