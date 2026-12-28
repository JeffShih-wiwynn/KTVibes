"""Unit tests for the host-local identity store and queue requester persistence."""
import json
from pathlib import Path
import tempfile
import unittest

from ktvibes.identities import AVATARS, IdentityStore
from ktvibes.queue import State


class IdentityStoreTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.path = Path(self.temp.name) / 'identities.json'
        self.store = IdentityStore(self.path)

    def tearDown(self):
        self.temp.cleanup()

    def test_create_update_delete_and_reload(self):
        item = self.store.create('  Kai  ', 'avatar-02')
        self.assertEqual(item['name'], 'Kai')
        self.assertEqual(item['avatar'], 'avatar-02')
        reloaded = IdentityStore(self.path)
        self.assertEqual(reloaded.items, [item])

        updated = self.store.update(item['id'], 'Kaia', 'avatar-10')
        self.assertEqual(updated['name'], 'Kaia')
        self.assertEqual(IdentityStore(self.path).find(item['id'])['avatar'], 'avatar-10')

        self.store.delete(item['id'])
        self.assertEqual(IdentityStore(self.path).items, [])

    def test_validation_and_corrupt_file_recovery(self):
        self.assertEqual(len(AVATARS), 10)
        for name, avatar in [('', 'avatar-01'), ('   ', 'avatar-01'), ('a' * 13, 'avatar-01'), ('OK', 'avatar-99')]:
            with self.assertRaises(ValueError):
                self.store.create(name, avatar)
        with self.assertRaises(KeyError):
            self.store.update('missing', 'Name', 'avatar-01')
        with self.assertRaises(KeyError):
            self.store.delete('missing')

        self.path.write_text('{not json', encoding='utf-8')
        self.assertEqual(IdentityStore(self.path).items, [])

        self.path.write_text(json.dumps([
            {'id': 'ok', 'name': 'Valid', 'avatar': 'avatar-01'},
            {'id': 'bad', 'name': 'BadAvatar', 'avatar': 'nope'},
            'not-a-dict',
        ]), encoding='utf-8')
        self.assertEqual([i['id'] for i in IdentityStore(self.path).items], ['ok'])

    def test_snapshot_and_queue_persistence_backward_compat(self):
        item = self.store.create('Mina', 'avatar-05')
        self.assertEqual(self.store.snapshot(item['id']), item)
        self.assertEqual(self.store.snapshot(None), {'id': None, 'name': 'Guest', 'avatar': None})
        self.assertEqual(self.store.snapshot('deleted'), {'id': None, 'name': 'Guest', 'avatar': None})

        queue_path = Path(self.temp.name) / 'queue.json'
        queue_path.write_text(json.dumps({
            'upcoming': [
                {'id': 'aaaaaaaaaaa', 'artist': 'A', 'title': 'Legacy'},
                {'id': 'bbbbbbbbbbb', 'artist': 'B', 'title': 'Attributed', 'requester': item},
            ]
        }), encoding='utf-8')
        state = State()
        state.restore(queue_path)
        self.assertIsNone(state.upcoming[0]['requester'])
        self.assertEqual(state.upcoming[1]['requester'], item)
        state.save()
        saved = json.loads(queue_path.read_text(encoding='utf-8'))
        self.assertNotIn('requester', saved['upcoming'][0])
        self.assertEqual(saved['upcoming'][1]['requester'], item)
