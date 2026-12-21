from pathlib import Path
import contextlib
import http.client
import json
import sqlite3
import sys
import threading
import uuid
import unittest

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "Tools"))
import usage


class Counter(unittest.TestCase):
    def setUp(self):
        self.db = sqlite3.connect(':memory:',check_same_thread=False)
        self.addCleanup(self.db.close)
        usage.setup(self.db)
        self.now = usage.today()
        self.row = dict.fromkeys(usage.FIELDS,False)
        self.row.update(receipt=str(uuid.uuid4()).upper(),version=1,joined=self.now-40)

    def submit(self, **updates):
        usage.accept(self.db,json.dumps(dict(self.row,**updates)).encode(),self.now)

    def counts(self):
        return {title:(n,base) for title,n,base in usage.metrics(self.db,self.now)}

    def test_replay(self):
        self.submit()
        self.submit(connected=True)
        self.submit(triedAgents=True, agentResult=True,day30=True,week30=True)
        self.submit()
        self.assertEqual(self.counts()['Connected and tried Agents'],(1,1))
        self.assertEqual(self.counts()['Day 30'],(1,1))
        self.assertNotIn(self.row['receipt'],str(list(self.db.iterdump())))
        self.assertNotIn(self.row['receipt'],usage.dashboard(list(usage.metrics(self.db,self.now)),False,self.now))

    def test_boundaries(self):
        self.submit(day7=True,week7=True)
        for days in [7,8,13,14,30,31,36,37]:
            self.submit(receipt=str(uuid.uuid4()).upper(),joined=self.now-days)
        counts = self.counts()
        self.assertEqual(counts['Day 7'],(1,8))
        self.assertEqual(counts['Day 30'],(0,4))
        self.assertEqual(counts['Days 7–13'],(1,6))
        self.assertEqual(counts['Days 30–36'],(0,2))

    def test_bad_reports(self):
        for invalid in [dict(host='ignored'),dict(receipt='no'),dict(version=True),dict(connected=1),
                        dict(agentResult=True),dict(day7=True),dict(joined=self.now+1),
                        dict(joined=self.now,week7=True),dict(joined=self.now,week30=True)]:
            with self.assertRaises(ValueError):
                self.submit(**invalid)
        self.assertEqual(self.counts()['Opted in'],(0,0))
        self.submit()
        with self.assertRaises(ValueError):
            self.submit(joined=self.now-10)

    def test_service(self):
        with usage.HTTPServer(('127.0.0.1',0),usage.Receiver) as server:
            server.db = self.db
            thread=threading.Thread(target=server.serve_forever,daemon=True)
            thread.start()
            def request(method="POST",path="/v1/usage",body=None):
                with contextlib.closing(http.client.HTTPConnection(*server.server_address,timeout=4)) as client:
                    client.request(method,path,body or json.dumps(self.row),{'Content-Type':'application/json'})
                    return client.getresponse().status
            try:
                self.assertEqual(request(),204)
                self.assertEqual(request(),204)
                self.assertEqual(request(body='{"question":"private"}'),400)
                self.assertEqual(request(body='x'*1025),413)
                self.assertEqual(request(path='/admin'),404)
                self.assertNotEqual(request(method='GET'),200)
                self.assertEqual(self.counts()['Opted in'],(1,1))
            finally:
                server.shutdown()
                thread.join()


if __name__ == '__main__':
    unittest.main()
