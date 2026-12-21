"""Raw binary -> one byte per line for $readmemh, zero-padded to the RAM size."""
import sys

data = open(sys.argv[1], 'rb').read()
size = int(sys.argv[2])
assert len(data) <= size, f'firmware is {len(data)} bytes, RAM is {size}'
print('\n'.join(f'{b:02x}' for b in data.ljust(size, b'\0')))
