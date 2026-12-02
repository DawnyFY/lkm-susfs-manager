#!/usr/bin/env python3
import unittest
from verify_log import REQUIRED, validate


class VerdictTests(unittest.TestCase):
    def setUp(self):
        self.log = ''.join(f'QEMU_TEST PASS {name}\n' for name in sorted(REQUIRED))
        self.log += 'QEMU_TEST RESULT=PASS\n'

    def test_complete(self):
        self.assertIsNone(validate(self.log, 0))

    def test_missing_assertions(self):
        for name in REQUIRED:
            with self.subTest(name=name):
                self.assertIsNotNone(validate(self.log.replace(f'QEMU_TEST PASS {name}\n', ''), 0))

    def test_process_failures(self):
        for rc in (1, 61, 124, 137):
            self.assertIsNotNone(validate(self.log, rc))

    def test_guest_failure(self):
        self.assertIsNotNone(validate('QEMU_TEST FAIL app_enoent\n' + self.log, 0))
        self.assertIsNotNone(validate(self.log + 'QEMU_TEST RESULT=FAIL\n', 0))

    def test_kernel_failure(self):
        for msg in ('Kernel panic', 'Oops:', 'BUG:', 'Unable to handle kernel',
                    'KASAN:', 'BPF: Invalid name_offset:2334469'):
            with self.subTest(msg=msg):
                self.assertIsNotNone(validate(self.log + msg, 0))

    def test_no_result(self):
        self.assertIsNotNone(validate(self.log.replace('QEMU_TEST RESULT=PASS\n', ''), 0))

    def test_duplicate_result(self):
        self.assertIsNotNone(validate(self.log + 'QEMU_TEST RESULT=PASS\n', 0))

    def test_old_false_positive(self):
        self.assertIsNotNone(validate('[t] RESULT=OK\n', 0))


if __name__ == '__main__':
    unittest.main()
