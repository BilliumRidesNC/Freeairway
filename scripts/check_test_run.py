"""Require a completed Flutter machine report with no skips in packaging CI."""
import json
import sys


def check(lines):
    passed = 0
    done = False
    for line in lines:
        # Flutter also writes blank lines and tool notices to stdout.
        if not line.lstrip().startswith("{"):
            continue
        event = json.loads(line)
        if event['type'] == 'testDone':
            if event.get('skipped') or event['result'] != 'success':
                raise ValueError(f"Skipped or failed test {event['testID']}")
            if not event.get('hidden'):
                passed += 1
        elif event['type'] == 'done':
            done = event['success'] is True
    if not done or not passed:
        raise ValueError('Empty or incomplete Flutter suite')
    return passed


if __name__ == '__main__':
    with open(sys.argv[1]) as stream:
        count = check(stream)
        if count < 139:
            raise ValueError(f'Expected at least 139 regression tests, saw {count}')
        print(f'{count} Flutter tests passed, zero skips')
