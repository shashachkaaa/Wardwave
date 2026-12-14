"""Offline checks. Requires Python 3 and the Docker Compose CLI, no daemon."""
import json
import os
from pathlib import Path
import subprocess
import tempfile
import unittest
from unittest.mock import Mock, patch

SCRIPT = Path(__file__).resolve().parents[1] / 'install.sh'
source = SCRIPT.read_text().split("<<'PYTHON'\n", 1)[1].split('\nPYTHON\n', 1)[0]
installer = {'__name__': 'installer'}
exec(compile(source, str(SCRIPT), 'exec'), installer)


class Installer(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.root = Path(tmp.name)
        self.state = dict(role='panel', panel='panel.example.org', sub='sub.example.org',
                          external=False, address='node.example.org', port=2222)

    def test_plans(self):
        for args in (['panel','--domain','panel.example.org'],
                     ['panel','--domain','panel.example.org','--sub','sub.example.org'],
                     ['panel','--domain','panel.example.org','--external-proxy'], ['node']):
            subprocess.run(['bash', SCRIPT, *args, '--plan'], check=True, capture_output=True)

    def test_invalid_inputs(self):
        for args in (['panel','--domain','panel.example.org','--sub','panel.example.org'],
                     ['panel','--domain','https://bad.example.org'],
                     ['node','--shape','eth0;bad'], ['node','--port','65536']):
            self.assertNotEqual(subprocess.run(['bash', SCRIPT, *args, '--plan'],
                                               capture_output=True).returncode, 0)

    def test_browser_registration(self):
        from unittest.mock import Mock
        installer['panel_files'](self.root,self.state)
        self.assertFalse((self.root/'admin.json').exists())
        empty=dict(isRegisterAllowed=True,isLoginAllowed=False)
        active=dict(isRegisterAllowed=False,isLoginAllowed=True)
        status=Mock(side_effect=[empty,active,active])
        compose=Mock()
        with patch.dict(installer,api=status,compose=compose,https=Mock()), patch('time.sleep'), patch('builtins.print') as output:
            for _ in range(2):
                installer['first_admin'](self.root,self.state,())
        self.assertTrue((self.root/'.initialized').exists())
        self.assertFalse((self.root/'.registering').exists())
        compose.assert_called_once_with(self.root,'caddy')
        self.assertIn('https://panel.example.org',str(output.call_args_list))
        self.assertNotIn('/setup-',str(output.call_args_list))
        self.assertNotIn('wwsetup',(self.root/'Caddyfile').read_text())
        self.assertTrue(all(c.args==('auth/status',) for c in status.call_args_list))

    def test_reset_uses_running_stack(self):
        from unittest.mock import Mock
        admin=Mock()
        docker=Mock(side_effect=[(str(self.root)+' true\n')*2,'volume'])
        with patch.dict(installer,run=docker,first_admin=admin,install_cli=Mock()):
            installer['manage_running_panel'](self.root,self.state)
        admin.assert_called_once()
        self.assertEqual([c.args[1] for c in docker.call_args_list],['inspect','volume'])
        self.assertTrue(all(c.kwargs['timeout']==20 for c in docker.call_args_list))

    def test_reset_stops_on_wrong_project(self):
        from unittest.mock import Mock
        admin=Mock()
        with patch.dict(installer,run=Mock(return_value='/other true'),first_admin=admin):
            with self.assertRaises(ValueError):
                installer['manage_running_panel'](self.root,self.state)
        admin.assert_not_called()

    def test_reset_after_proxy_only(self):
        from unittest.mock import Mock
        (self.root/'.initialized').touch()
        self.state['reset_admin']=True
        active=dict(isRegisterAllowed=False,isLoginAllowed=True)
        empty=dict(isRegisterAllowed=True,isLoginAllowed=False)
        actions=[]
        def proxy(*args):
            actions.append('https')
        with patch.dict(installer,api=Mock(side_effect=[active,empty,active]),compose=Mock(),
                        https=proxy,backup_admin_reset=lambda root:actions.append("backup"),
                        run=lambda *args:actions.append(args[-1])), patch('time.sleep'):
            installer['first_admin'](self.root,self.state,())
        self.assertEqual(actions,['backup','https','--reset-admin'])
        self.assertFalse((self.root/'.registering').exists())

    def test_cli_install(self):
        target=self.root/'bin'/'wardwave'
        with patch.dict(os.environ,WARDWAVE_INSTALLER=str(SCRIPT)):
            for _ in range(2):
                installer['install_cli'](target)
                self.assertEqual(target.read_bytes(),SCRIPT.read_bytes())
                self.assertTrue(os.access(target,os.X_OK))
            help_text=subprocess.check_output([target,'--help'],text=True)
            self.assertIn('--reset-admin',help_text)
            target.write_text('other program')
            with self.assertRaises(ValueError):
                installer['install_cli'](target)
            self.assertEqual(target.read_text(),'other program')

    def test_reset_interrupt(self):
        active=dict(isRegisterAllowed=False,isLoginAllowed=True)
        empty=dict(isRegisterAllowed=True,isLoginAllowed=False)
        self.state['reset_admin']=True
        (self.root/'.initialized').touch()
        link='https://panel.example.org'
        for completed in (True,False):
            status=Mock(side_effect=[active,empty if completed else active,active])
            compose=Mock()
            with patch.dict(installer,api=status,compose=compose,https=Mock(),
                            backup_admin_reset=Mock(),run=Mock(side_effect=KeyboardInterrupt)), \
                    patch('time.sleep'), patch('builtins.print') as output:
                if completed:
                    installer['first_admin'](self.root,self.state,())
                else:
                    with self.assertRaisesRegex(ValueError,'Сброс не выполнен'):
                        installer['first_admin'](self.root,self.state,())
                self.assertEqual(link in str(output.call_args_list),completed)
                self.assertFalse((self.root/'.registering').exists())
                compose.assert_called_once_with(self.root,'caddy')

    def test_terminal_registration(self):
        self.state['register_admin']=True
        (self.root/'.registering').touch()
        (self.root/'.initialized').touch()
        active=dict(isRegisterAllowed=False,isLoginAllowed=True)
        empty=dict(isRegisterAllowed=True,isLoginAllowed=False)
        api=Mock(side_effect=[empty,{'accessToken':'private-token'},active])
        password='Aa0'*8
        proxy=Mock()
        compose=Mock()
        with patch.dict(installer,api=api,https=proxy,compose=compose), \
                patch('builtins.input',return_value='owner'),patch('builtins.print') as output, \
                patch('getpass.getpass',side_effect=['short',password,'oops',password,password]):
            installer['first_admin'](self.root,self.state,())
        proxy.assert_called_once()
        self.assertEqual(api.call_args_list[1].args,('auth/register',dict(username='owner',password=password)))
        compose.assert_called_once_with(self.root,'caddy')
        self.assertFalse((self.root/'.registering').exists())
        for secret in (password,'private-token'):
            self.assertNotIn(secret,str(output.call_args_list))

    def test_terminal_registration_requires_pending_and_open(self):
        self.state['register_admin']=True
        proxy=Mock()
        for active in (False,True):
            if active:
                (self.root/'.registering').touch()
            api=Mock(return_value=dict(isRegisterAllowed=not active,isLoginAllowed=active))
            with patch.dict(installer,api=api,https=proxy),self.assertRaises(ValueError):
                installer['first_admin'](self.root,self.state,())
            api.assert_called_once_with('auth/status')
        proxy.assert_not_called()

    def test_missing_admin_in_existing_database(self):
        (self.root/'.initialized').touch()
        with patch.dict(installer,api=lambda path:dict(isRegisterAllowed=True)):
            with self.assertRaises(ValueError):
                installer['first_admin'](self.root,self.state,())

    def test_migrate_private_setup(self):
        installer['panel_files'](self.root,self.state)
        original=(self.root/'Caddyfile').read_bytes()
        active=dict(isRegisterAllowed=False,isLoginAllowed=True)
        empty=dict(isRegisterAllowed=True,isLoginAllowed=False)
        files=[self.root/name for name in ('setup.yml','setup.Caddyfile')]
        for initial in (empty,active):
            for path in files:
                path.touch()
            (self.root/'.registering').touch()
            compose=Mock()
            with patch.dict(installer,api=Mock(side_effect=[initial,active]),compose=compose,
                            https=Mock()), patch('time.sleep'):
                installer['first_admin'](self.root,self.state,('up','-d'))
            compose.assert_called_once_with(self.root,'up','-d','--force-recreate','caddy')
            self.assertFalse(any(path.exists() for path in files))
            self.assertEqual(original,(self.root/'Caddyfile').read_bytes())

    def test_external_registration(self):
        self.state['external']=True
        status=Mock(side_effect=[dict(isRegisterAllowed=True,isLoginAllowed=False),
                                 dict(isRegisterAllowed=False,isLoginAllowed=True)])
        compose=Mock()
        with patch.dict(installer,api=status,compose=compose),patch('time.sleep'):
            installer['first_admin'](self.root,self.state,())
        compose.assert_not_called()

    def test_bootstrap(self):
        installer['panel_files'](self.root, self.state)
        created=[]
        def fake(path,data=None,token=None,service=False):
            if data is not None:
                created.append(path)
            if path=='tokens':
                self.assertNotIn('*',data['scopes'])
                return {'token':'test.jwt.token'}
            if path=='nodes':
                return dict(data,uuid='node-1') if data else []
            if path=='auth/status':
                return {'isRegisterAllowed':not created}
            return {'auth/login':{'accessToken':'admin'}, 'config-profiles':{'configProfiles':[{'uuid':'p'}]},
                    'config-profiles/p/inbounds':{'inbounds':[{'uuid':'i','port':1234,'activeSquads':['a']}]},
                    'hosts':[], 'keygen':{'secretKey':'a'*64}}.get(path,{})
        with patch.dict(installer, api=fake), patch('sys.stdin.isatty',return_value=True), \
                patch('builtins.input',return_value='owner'),patch('getpass.getpass',return_value='test'):
            installer['bootstrap'](self.root, self.state)
            files={p:p.read_bytes() for p in self.root.iterdir()}
            installer['bootstrap'](self.root, self.state)
            self.assertEqual(files,{p:p.read_bytes() for p in self.root.iterdir()})
        self.assertEqual(created,['auth/login','tokens','nodes','hosts'])
        self.assertTrue(all(p.stat().st_mode & 0o077 == 0 for p in files))
        self.assertNotIn('test.jwt.token',(self.root/'.env').read_text())
        self.assertEqual(json.loads((self.root/'node.json').read_text())['NODE_PORT'],2222)

    def test_existing_database(self):
        with patch.dict(installer, run=lambda *a,**kw:'remnawave-db-data'):
            with self.assertRaises(ValueError):
                installer['preflight'](self.state)

    def test_resume_legacy_install(self):
        installer['panel_files'](self.root, self.state)
        path = self.root/'docker-compose.yml'
        path.write_text(path.read_text().replace(installer['component_image'](installer['SUB']),
                                                 'ghcr.io/shashachkaaa/wardwave-subscription-page:latest'))
        before = {p:p.read_bytes() for p in self.root.iterdir() if p != path}
        calls=[]
        with patch.dict(installer, compose=lambda root,*args:calls.append(args)):
            installer['prepare_images'](self.root, self.state)
        self.assertIn(installer['component_image'](installer['SUB']),path.read_text())
        self.assertEqual(before,{p:p.read_bytes() for p in self.root.iterdir() if p!=path})
        self.assertEqual(calls,[('config','--quiet'),('pull','--policy','missing')])
        installer['compose'](self.root,'config','--quiet')

    def test_pull_denied(self):
        installer['panel_files'](self.root,self.state)
        def fail(root,*args):
            if args[0]=='pull':
                raise subprocess.CalledProcessError(1,args)
        with patch.dict(installer,compose=fail), patch('subprocess.run') as cmd:
            with self.assertRaisesRegex(ValueError,'Сборка на сервере отключена'):
                installer['prepare_images'](self.root,self.state)
            cmd.assert_not_called()
        self.assertFalse((self.root/'.pulled').exists())

    def test_slow_panel(self):
        from unittest.mock import Mock
        inspect = Mock(side_effect=['running starting false 0','running unhealthy false 0',
                                    'running healthy false 0'])
        with patch.dict(installer,run=inspect), patch('time.sleep'), \
                patch('time.monotonic',side_effect=[0,0,265]):
            installer['wait_panel']()
        self.assertEqual(inspect.call_count,3)

    def test_panel_failures(self):
        for result in ('running unhealthy false 0','exited unhealthy true 1',
                       'running starting false 3'):
            with patch.dict(installer,run=lambda *a,**kw:result), \
                    patch('time.sleep') as sleep, self.assertRaises(ValueError):
                installer['wait_panel'](timeout=0 if 'false 0' in result else 600)
            sleep.assert_not_called()

    def test_private_diagnostics(self):
        from io import StringIO
        state = dict(Status='restarting', OOMKilled=True,
                     Health={'Log':[dict(ExitCode=7, Output='private-response')]})
        output = StringIO()
        with patch.dict(installer, run=lambda *a,**kw:json.dumps([state,3])), \
                patch('subprocess.run') as logs, patch('sys.stderr',output):
            logs.return_value.stdout = 'Database migration failed! P1001 private-token'
            installer['panel_diagnostics']()
        self.assertIn('OOMKilled=True',output.getvalue())
        self.assertIn('P1001',output.getvalue())
        self.assertIn('curl: 7',output.getvalue())
        self.assertNotIn('private',output.getvalue())

    def test_architecture(self):
        from types import SimpleNamespace
        for machine,arch in [('x86_64','amd64'),('aarch64','arm64')]:
            with patch('os.uname',return_value=SimpleNamespace(machine=machine)):
                for role in installer['COMPONENTS']:
                    self.assertTrue(installer['component_image'](role).endswith('-'+arch))


if __name__=='__main__':
    unittest.main()
