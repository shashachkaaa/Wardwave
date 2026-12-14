#!/usr/bin/env bash
# Wardwave installer. Usage: sudo bash install.sh [panel|node] [options]
set -euo pipefail
umask 077
export PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin
export WARDWAVE_INSTALLER="${BASH_SOURCE[0]}"
if [[ ${BASH_SOURCE[0]##*/} == wardwave ]]; then
    if [[ $# == 0 ]]; then
        # The managed menu returns 42 to request a protected administrator reset.
        echo 'Для сброса на старой версии панели выйдите из меню и запустите wardwave --reset-admin.' >&2
        code=0
        docker exec -it remnawave cli --managed || code=$?
        if [[ $code != 42 ]]; then exit "$code"; fi
        set -- --reset-admin
    fi
    set -- panel "$@"
fi
if ! command -v python3 >/dev/null; then
    if [[ $EUID != 0 || " $* " == *' --plan '* || " $* " == *' --help '* ]]; then
        echo 'Требуется Python 3.9+' >&2
        exit 1
    fi
    apt-get update
    apt-get install -y python3 ca-certificates
fi
exec python3 -I -c "$(cat <<'PYTHON'
import argparse
import fcntl
import getpass
import http.client
import ipaddress
import json
import os
import re
import secrets
import shutil
import socket
import subprocess
import sys
import tempfile
import time
from pathlib import Path

PANEL = 'remnawave'
SUB = 'remnawave-subscription-page'
NODE = 'remnanode'
API_PORT = 3000
SCOPES = ['system:metadata', 'subscription-page-configs:get',
          'subscription-page-configs:list', 'subscriptions:subpage-config']
PANEL_YAML = """name: wardwave
services:
  remnawave-db:
    image: postgres:18.4
    container_name: remnawave-db
    restart: always
    shm_size: 512mb
    environment:
      POSTGRES_DB: postgres
      POSTGRES_USER: postgres
      POSTGRES_PASSWORD: ${POSTGRES_PASSWORD:?}
      TZ: UTC
    volumes:
      - remnawave-db-data:/var/lib/postgresql
    healthcheck:
      test: ["CMD", "pg_isready", "-U", "postgres", "-d", "postgres"]
      interval: 5s
      timeout: 5s
      retries: 20

  remnawave-redis:
    image: valkey/valkey:9-alpine
    container_name: remnawave-redis
    restart: always
    command: ["valkey-server", "--save", "", "--appendonly", "no", "--maxmemory-policy", "noeviction", "--unixsocket", "/var/run/valkey/valkey.sock", "--unixsocketperm", "777", "--port", "0"]
    volumes:
      - valkey-socket:/var/run/valkey
    healthcheck:
      test: ["CMD", "valkey-cli", "-s", "/var/run/valkey/valkey.sock", "ping"]
      interval: 5s
      timeout: 5s
      retries: 20

  remnawave:
    image: ghcr.io/shashachkaaa/wardwave-backend:latest
    container_name: remnawave
    restart: always
    env_file: .env
    volumes:
      - valkey-socket:/var/run/valkey
    ports:
      - "127.0.0.1:3000:3000"
      - "127.0.0.1:3001:3001"
    depends_on:
      remnawave-db: {condition: service_healthy}
      remnawave-redis: {condition: service_healthy}
    ulimits:
      nofile: {soft: 1048576, hard: 1048576}
    healthcheck:
      test: ["CMD", "curl", "-fsS", "http://localhost:3001/health"]
      start_period: 45s
      interval: 10s
      timeout: 5s
      retries: 12
"""
SUB_YAML = """
  remnawave-subscription-page:
    image: ghcr.io/shashachkaaa/wardwave-subscription-page:latest
    container_name: remnawave-subscription-page
    restart: always
    env_file: subscription.env
    depends_on:
      remnawave: {condition: service_healthy}
    ports:
      - "127.0.0.1:3010:3010"
    healthcheck:
      test: ["CMD", "curl", "-fsS", "-o", "/dev/null", "http://127.0.0.1:3010/internal/health"]
      interval: 5s
      timeout: 4s
      retries: 18
"""
PROXY = """
  caddy:
    image: caddy:2-alpine
    restart: always
    ports:
      - "80:80"
      - "443:443"
    volumes:
      - ./Caddyfile:/etc/caddy/Caddyfile:ro
      - certificates:/data
      - caddy-config:/config
"""
STORAGE = """
networks:
  default:
    name: remnawave-network
volumes:
  remnawave-db-data:
    name: remnawave-db-data
  valkey-socket:
"""
NODE_YAML = """name: wardnode
services:
  remnanode:
    image: ghcr.io/shashachkaaa/wardnode:latest
    container_name: remnanode
    network_mode: host
    cap_add: [NET_ADMIN]
    restart: always
    env_file: .env
    ulimits:
      nofile: {soft: 1048576, hard: 1048576}
"""

def run(*cmd, capture=False, cwd=None, timeout=None):
    if cmd[:2]==('docker','compose') and cmd[-1]=='caddy':
        print('Применяю настройки Caddy…',flush=True)
        timeout=270
    p = subprocess.run(cmd, check=True, cwd=cwd, text=True, timeout=timeout,
                       stdout=subprocess.PIPE if capture else None)
    return p.stdout.strip() if capture else None

def docker_setup():
    if not shutil.which('docker'):
        info = dict(line.split('=', 1) for line in Path('/etc/os-release').read_text().splitlines() if '=' in line)
        distro = info.get('ID', '').strip('"')
        suite = info.get('VERSION_CODENAME', '').strip('"')
        if distro not in ('debian','ubuntu') or not re.fullmatch('[a-z]+', suite):
            raise ValueError('Установите Docker Engine с Compose v2 для вашей ОС.')
        run('apt-get','update')
        run('apt-get','install','-y','ca-certificates','curl')
        url = 'https://download.docker.com/linux/' + distro
        key = Path('/etc/apt/keyrings/wardwave-docker.asc')
        source = Path('/etc/apt/sources.list.d/wardwave-docker.list')
        if not key.parent.exists():
            key.parent.mkdir()
            key.parent.chmod(0o755)
        if not key.exists():
            text = run('curl','-fsSL',url+'/gpg',capture=True)
            if not text.startswith('-----BEGIN PGP PUBLIC KEY BLOCK-----'):
                raise ValueError('Ошибка ключа репозитория Docker')
            key.write_text(text+'\n')
            key.chmod(0o644)
        if not source.exists():
            source.write_text(f'deb [signed-by={key}] {url} {suite} stable\n')
            source.chmod(0o644)
        run('apt-get','update')
        run('apt-get','install','-y','docker-ce','docker-ce-cli','containerd.io','docker-compose-plugin')
        run('systemctl','enable','--now','docker')
    elif subprocess.run(['docker','info'],stdout=subprocess.DEVNULL,stderr=subprocess.DEVNULL).returncode:
        run('systemctl','start','docker')
    run('docker','info',capture=True)
    if subprocess.run(['docker','compose','version'],stdout=subprocess.DEVNULL,stderr=subprocess.DEVNULL).returncode:
        run('apt-get','update')
        run('apt-get','install','-y','docker-compose-plugin')
    if '--wait-timeout' not in run('docker','compose','up','--help',capture=True):
        raise ValueError('Обновите Docker Compose до версии с поддержкой --wait-timeout.')

def domain(value):
    value = value.strip().lower()
    if len(value)>253 or not re.fullmatch(r'(?:[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?\.)+[a-z]{2,63}',value):
        raise ValueError('Введите доменное имя без протокола, пути или порта.')
    return value

def address(value):
    try:
        return str(ipaddress.ip_address(value))
    except ValueError:
        return domain(value)

def write(path, text):
    with tempfile.NamedTemporaryFile('w',dir=path.parent,delete=False) as f:
        f.write(text)
    os.replace(f.name,path)

def install_cli(target=Path('/usr/local/bin/wardwave')):
    source=Path(os.environ['WARDWAVE_INSTALLER'])
    if source == target:
        return
    if target.is_symlink() or (target.exists() and
            (not target.is_file() or not target.read_bytes().startswith(b'#!/usr/bin/env bash\n# Wardwave installer.'))):
        raise ValueError(f'{target} уже существует. Чужой файл сохранён.')
    target.parent.mkdir(parents=True,exist_ok=True)
    write(target,source.read_text())
    target.chmod(0o755)
    print('Wardwave Rescue CLI установлен. Команда: wardwave')

def panel_files(root, state):
    panel, sub = state['panel'], state['sub']
    password = secrets.token_hex(32)
    write(root/'.env', f"""APP_PORT=3000
METRICS_PORT=3001
API_INSTANCES=1
APP_SECRET={secrets.token_hex(64)}
METRICS_USER=admin
METRICS_PASS={secrets.token_hex(32)}
WEBHOOK_SECRET_HEADER={secrets.token_hex(32)}
POSTGRES_USER=postgres
POSTGRES_DB=postgres
POSTGRES_PASSWORD={password}
DATABASE_URL=postgresql://postgres:{password}@remnawave-db:5432/postgres
REDIS_SOCKET=/var/run/valkey/valkey.sock
PANEL_DOMAIN={panel}
FRONT_END_DOMAIN=https://{panel}
SUB_PUBLIC_DOMAIN={sub or panel+'/api/sub'}
""")
    compose = PANEL_YAML
    sites = [(panel,'remnawave:3000')]
    if sub:
        compose += SUB_YAML
        write(root/'subscription.env','')
        sites.append((sub,SUB+':3010'))
    if not state['external']:
        compose += PROXY
        config = ''
        for host, upstream in sites:
            config += host+' {\n\treverse_proxy '+upstream+' {\n\t\theader_up -X-Remnawave-Real-IP\n\t\theader_up -X-Real-IP\n\t\theader_up -CF-Connecting-IP\n\t}\n}\n'
        write(root/'Caddyfile',config)
    compose += STORAGE
    if not state['external']:
        compose += '  certificates:\n  caddy-config:\n'
    write(root/'docker-compose.yml',ready_images(compose))

def node_files(root, payload, shape):
    key, port = payload['SECRET_KEY'],payload['NODE_PORT']
    if not re.fullmatch('[A-Za-z0-9+/=_-]{40,64000}',key) or type(port)!=int or not 1<=port<=65535:
        raise ValueError('Проверьте ключ и порт WardNode.')
    env = f'NODE_PORT={port}\nSECRET_KEY={key}\n'
    if shape:
        if not re.fullmatch('[a-zA-Z0-9_.-]{1,15}',shape) or shape=='lo' or not (Path('/sys/class/net')/shape).exists():
            raise ValueError('Не найден выделенный сетевой интерфейс.')
        env += f'WARD_SHAPE_INTERFACE={shape}\n'
    write(root/'.env',env)
    write(root/'docker-compose.yml',ready_images(NODE_YAML))

def api(route, data=None, token=None, service=False):
    headers = {'X-Forwarded-Proto':'https','X-Forwarded-For':'127.0.0.1',
               'Content-Type':'application/json','User-Agent':'Wardwave installer'}
    if token:
        headers['Authorization']='Bearer '+token
        if not service:headers['X-Remnawave-Client-Type']='browser'
    conn=http.client.HTTPConnection('127.0.0.1', API_PORT, timeout=30)
    try:
        conn.request('POST' if data is not None else 'GET','/api/'+route,
                     json.dumps(data) if data is not None else None,headers)
        res=conn.getresponse()
        if not 200<=res.status<300:
            raise ValueError(f'API {route}: HTTP {res.status}. Проверьте журналы панели.')
        return json.load(res)['response']
    finally:
        conn.close()

def setup_proxy(root,state):
    host=domain(state['panel'])
    original=(root/'Caddyfile').read_text()
    prefix=host+' {\n\treverse_proxy remnawave:3000 {'
    if not original.startswith(prefix):
        raise ValueError('Изменён Caddyfile. Проверьте конфигурацию вручную.')
    key=secrets.token_hex(32)
    path='/setup-'+key
    guard=f"""    route {{
        handle {path} {{
            header Set-Cookie "__Host-wwsetup={key}; Path=/; Secure; HttpOnly; SameSite=Lax"
            header Cache-Control "no-store"
            header Referrer-Policy "no-referrer"
            header Location /
            respond 303
        }}
        @locked not header Cookie *__Host-wwsetup={key}*
        respond @locked "Private setup" 403
    }}
"""
    write(root/'setup.Caddyfile',original.replace(host+' {\n',host+' {\n'+guard,1))
    write(root/'setup.yml','services:\n  caddy:\n    volumes:\n      - ./setup.Caddyfile:/etc/caddy/Caddyfile:ro\n')
    compose(root,'-f','setup.yml','up','-d','--pull','never','--force-recreate','caddy')
    https([host])
    # Verify the running proxy before allowing a reset.
    if run('curl','-sS','--max-time','10','--noproxy','*',
           '--resolve',host+':443:127.0.0.1','https://'+host+'/',capture=True)!='Private setup':
        raise ValueError('Не удалось подтвердить защиту регистрации.')
    return 'https://'+host+path

def backup_admin_reset(root):
    print('Создаю резервную копию PostgreSQL (до 5 минут)…',flush=True)
    with tempfile.NamedTemporaryFile(dir=root) as dump:
        subprocess.run(['docker','exec','remnawave-db','pg_dump','-U','postgres',
                        '-Fc','postgres'],stdout=dump,check=True,timeout=300)
        if os.fstat(dump.fileno()).st_size == 0:
            raise ValueError('Не удалось создать копию базы.')
        os.fsync(dump.fileno())
        target=root/('before-reset-'+secrets.token_hex(6)+'.dump')
        os.link(dump.name,target)
    print('Резервная копия базы:',target,flush=True)

def manage_running_panel(root,state):
    # Admin recovery only needs the existing services. Never restart the database or API.
    print('Проверяю Docker и работающую панель (до 20 секунд)…',flush=True)
    fmt='{{index .Config.Labels "com.docker.compose.project.working_dir"}} {{.State.Running}}'
    result=run('docker','inspect','--format',fmt,PANEL,'remnawave-db',capture=True,timeout=20)
    if result.splitlines()!=[str(root)+' true']*2:
        raise ValueError('Проверьте, что панель и PostgreSQL запущены из '+str(root))
    print('Проверяю том PostgreSQL (до 20 секунд)…',flush=True)
    run('docker','volume','inspect','remnawave-db-data',capture=True,timeout=20)
    install_cli()
    first_admin(root,state,('up','-d','--pull','never','--wait','--wait-timeout','240'))
    print('Панель: https://'+state['panel'])

def register_in_terminal():
    username=input('Новый логин администратора: ').strip()
    if not username:
        raise ValueError('Укажите логин.')
    print('Минимум 24 символа, заглавная и строчная латинские буквы и цифра. Ввод скрыт.')
    while True:
        password=getpass.getpass('Новый пароль: ')
        if len(password)<24 or not all(re.search(pattern,password) for pattern in ('[a-z]','[A-Z]','[0-9]')):
            print('Пароль не соответствует требованиям. Повторите ввод.')
            continue
        if password==getpass.getpass('Повторите пароль: '):
            break
        print('Пароли не совпадают. Повторите ввод.')
    api('auth/register',{'username':username,'password':password})

def first_admin(root,state,up):
    print('Запрашиваю статус регистрации у панели (до 30 секунд)…',flush=True)
    status=api('auth/status')
    reset=state.get('reset_admin',False)
    pending=root/'.registering'
    terminal=state.get('register_admin',False)
    if terminal and (reset or state['external'] or not pending.is_file() or
                     not status['isRegisterAllowed'] or status['isLoginAllowed']):
        raise ValueError('Нет открытой регистрации через встроенный Caddy. Учётные записи не изменены.')
    if reset and state['external']:
        raise ValueError('Сброс поддерживается только со встроенным Caddy.')
    if status['isRegisterAllowed'] and (root/'.initialized').exists() and not pending.exists():
        raise ValueError('Нет администратора в ранее настроенной базе. Проверьте подключение.')
    if reset and not status['isRegisterAllowed']:
        backup_admin_reset(root)
    if status['isRegisterAllowed'] or reset:
        if state['external']:
            link='https://'+state['panel']
            print('Ограничьте доступ к регистрации своим IP на внешнем прокси.')
        else:
            link=setup_proxy(root,state)
        write(pending,'ok')
        if reset and not status['isRegisterAllowed']:
            print('Подтверждение удалит администратора и его passkeys. В старом меню выберите Reset superadmin. '
                  'Если после сообщения об успешном сбросе CLI зависнет, нажмите Ctrl+C один раз.',flush=True)
            try:
                run('docker','exec','-it',PANEL,'cli','--reset-admin')
            except (KeyboardInterrupt,subprocess.CalledProcessError,OSError) as exc:
                # Older images can leave the Redis connection open after deletion.
                print('CLI прерван.',exc,'Проверяю, завершился ли сброс…',flush=True)
            status=api('auth/status')
            if not status['isRegisterAllowed']:
                if status['isLoginAllowed']:
                    compose(root,*up,'caddy')
                    pending.unlink()
                    for name in ('setup.yml','setup.Caddyfile'):
                        (root/name).unlink(missing_ok=True)
                raise ValueError('Сброс не выполнен.')
        if terminal:
            register_in_terminal()
            status=api('auth/status')
            if status['isRegisterAllowed']:
                raise ValueError('Панель не подтвердила завершение регистрации.')
        else:
            print('Откройте личную ссылку и задайте логин и пароль администратора. '
                  'Не пересылайте ссылку.\n'+link,flush=True)
            while status['isRegisterAllowed']:
                time.sleep(3)
                status=api('auth/status')
    if not status['isLoginAllowed']:
        raise ValueError('Вход отключён. Проверьте состояние панели.')
    write(root/'.initialized','ok')
    if pending.exists():
        if not state['external']:
            compose(root,*up,'caddy')
            for name in ('setup.yml','setup.Caddyfile'):
                (root/name).unlink(missing_ok=True)
        pending.unlink()
        (root/'admin.json').unlink(missing_ok=True)
        print('Регистрация завершена.')

def bootstrap(root,state):
    subfile=root/'subscription.env'
    need_sub=state['sub'] and not subfile.stat().st_size
    need_node=state['address'] and not (root/'.node-created').exists() and not (root/'node.json').exists()
    if not need_sub and not need_node:
        return
    print('Для настройки подписок или ноды подтвердите вход. Данные не сохраняются.')
    if not sys.stdin.isatty():
        raise ValueError('Продолжите в интерактивном терминале через bash install.sh panel.')
    token=api('auth/login',{'username':input('Логин администратора: ').strip(),
                            'password':getpass.getpass('Пароль: ')})['accessToken']
    if need_sub:
        issued=api('tokens',{'name':'Wardwave subscription','expiresInDays':365,'scopes':SCOPES},token)
        jwt=issued['token']
        if not re.fullmatch('[a-zA-Z0-9._-]+',jwt):
            raise ValueError('Некорректный формат токена')
        api('system/metadata',token=jwt,service=True)
        api('subscription-page-configs',token=jwt,service=True)
        write(subfile,'APP_PORT=3010\nTRUST_PROXY=1\nREMNAWAVE_PANEL_URL=http://remnawave:3000\nREMNAWAVE_API_TOKEN='+jwt+'\n')
    if need_node:
        provision_node(root,state,token)
        write(root/'.node-created','ok')

def provision_node(root,state,token):
    target=state['address']
    port=state['port']
    profiles=api('config-profiles',token=token)['configProfiles']
    if len(profiles)!=1:
        raise ValueError('Автоподключение требует единственного стартового профиля.')
    profile=profiles[0]['uuid']
    inbounds=api('config-profiles/'+profile+'/inbounds',token=token)['inbounds']
    if len(inbounds)!=1 or not inbounds[0]['activeSquads'] or not inbounds[0].get('port'):
        raise ValueError('Нужен стартовый профиль с одним входящим подключением в скваде.')
    inbound=inbounds[0]
    if inbound['port']==port:
        raise ValueError('Порт управления занят входящим подключением.')
    name='WardNode-01'
    node=next((n for n in api('nodes',token=token) if n['address']==target),None)
    if not node:
        node=api('nodes',{'address':target,'name':name,'port':port,'isTrafficTrackingActive':True,
                          'configProfile':{'activeConfigProfileUuid':profile,
                                           'activeInbounds':[inbound['uuid']]}},token)
    if node['name']!=name or node['port']!=port:
        raise ValueError('Адрес уже занят другой нодой.')
    if not any(h['address']==target and h['port']==inbound['port'] for h in api('hosts',token=token)):
        api('hosts',{'remark':name,'address':target,'port':inbound['port'],'nodes':[node['uuid']],
                     'inbound':{'configProfileUuid':profile,'configProfileInboundUuid':inbound['uuid']}},token)
    payload={'NODE_PORT':port,'SECRET_KEY':api('keygen',token=token)['secretKey']}
    write(root/'node.json',json.dumps(payload)+'\n')
    print(f"Порт клиентов: {inbound['port']}. Порт управления {port}/TCP разрешите только с IP панели.")

def compose(root,*args):
    run('docker','compose','-f','docker-compose.yml',*args,cwd=root)

def preflight(state):
    names=set(run('docker','ps','-a','--format','{{.Names}}',capture=True).splitlines())
    if state['role']=='panel':
        conflicts=names.intersection({PANEL,SUB,'remnawave-db','remnawave-redis'})
        volumes=run('docker','volume','ls','-q',capture=True).splitlines()
        networks=run('docker','network','ls','--format','{{.Name}}',capture=True).splitlines()
        if 'remnawave-db-data' in volumes or 'remnawave-network' in networks:
            raise ValueError('Обнаружена сеть или база панели. Используйте инструкцию миграции.')
        ports=[3000,3001]+([3010] if state['sub'] else [])+([] if state['external'] else [80,443])
    else:
        conflicts=names.intersection({NODE})
        ports=[state['port']]
    if conflicts:
        raise ValueError('Уже существуют контейнеры: '+', '.join(sorted(conflicts)))
    for port in ports:
        with socket.socket() as sock:
            try:
                sock.bind(('0.0.0.0',port))
            except OSError:
                raise ValueError(f'Порт {port} занят или недоступен.') from None

def ready(port):
    for _ in range(60):
        try:
            with socket.create_connection(('127.0.0.1',port),timeout=2):
                return
        except OSError:
            time.sleep(2)
    raise ValueError(f'Сервис на порту {port} не ответил.')

def https(hosts):
    import ssl
    context=ssl.create_default_context()
    pending=set(hosts)
    print('Проверяю выпуск сертификатов HTTPS…',flush=True)
    for _ in range(30):
        for host in list(pending):
            try:
                with socket.create_connection(('127.0.0.1',443),timeout=3) as raw:
                    with context.wrap_socket(raw,server_hostname=host) as tls:
                        pending.remove(host)
            except OSError:
                pass
        if not pending:
            return
        time.sleep(4)
    raise ValueError('Сертификат ещё не готов для '+', '.join(pending)+'. Проверьте DNS, порты 80/443 и журнал Caddy.')

# These images are built on native GitHub runners, never on a customer's VPS.
COMPONENTS = {
    SUB: ('subscription', '78a32aa091c4878552b42e3e19edb59eefbd42f9', 'wardwave-subscription-page'),
    NODE: ('node', 'a9484d3f7ce5e5135bcce386bb26c0485d805301', 'wardnode'),
}

def component_image(role):
    machine = os.uname().machine
    arch = {'x86_64': 'amd64', 'amd64': 'amd64', 'aarch64': 'arm64', 'arm64': 'arm64'}.get(machine)
    if not arch:
        raise ValueError(f'Нет готового образа для {machine}. Поддерживаются amd64 и arm64.')
    name, commit, _ = COMPONENTS[role]
    return f'ghcr.io/shashachkaaa/wardwave-backend:{name}-{commit}-{arch}'

def ready_images(text):
    for role, (_, commit, slug) in COMPONENTS.items():
        for old in (f'ghcr.io/shashachkaaa/{slug}:latest', f'wardwave-local/{slug}:{commit[:12]}'):
            line = '    image: ' + old + '\n'
            if line in text:
                text = text.replace(line, '    image: ' + component_image(role) + '\n')
    return text

def prepare_images(root, state):
    path = root/'docker-compose.yml'
    original = path.read_text()
    updated = ready_images(original)
    if updated != original:
        # Resume interrupted pre-bootstrap installs, leaving domains and secrets intact.
        write(path, updated)
    compose(root, 'config', '--quiet')
    try:
        compose(root, 'pull', '--policy', 'missing')
    except subprocess.CalledProcessError:
        raise ValueError('Не удалось скачать готовые образы. Сборка на сервере отключена. '
                         'Проверьте доступ к реестру и повторите запуск.') from None

def panel_diagnostics():
    # Keep raw logs, environment variables and health response bodies private.
    info = json.loads(run('docker','inspect','--format',
                          '[{{json .State}},{{.RestartCount}}]',PANEL,capture=True))
    state, restarts = info
    health = state.get('Health', {})
    checks = health.get('Log', [])
    print(f"Панель: {state['Status']}, health={health.get('Status','-')}, "
          f"перезапусков={restarts}, OOMKilled={state['OOMKilled']}",file=sys.stderr)
    if checks:
        print('Код последней проверки curl:',checks[-1]['ExitCode'],file=sys.stderr)
    if state['OOMKilled']:
        print('Docker сообщил о нехватке памяти. Проверьте free -h и лимит контейнера.',file=sys.stderr)
    print('Свободное место на разделе /opt:',shutil.disk_usage('/opt').free//2**20,'MiB',file=sys.stderr)
    for line in Path('/proc/meminfo').read_text().splitlines():
        if line.startswith(('MemTotal:', 'MemAvailable:', 'SwapFree:')):
            print(line,file=sys.stderr)
    logs = subprocess.run(['docker','logs','--tail','100',PANEL],stdout=subprocess.PIPE,
                          stderr=subprocess.STDOUT,text=True,errors='replace',timeout=10).stdout
    logs = logs[logs.rfind('Starting entrypoint script...'):] if 'Starting entrypoint script...' in logs else logs
    for marker, message in [
        ('Database migration failed!', 'Ошибка миграции PostgreSQL'),
        ('Database seeding failed!', 'Ошибка заполнения базы'),
        ('Entrypoint script completed.', 'Миграции и заполнение базы завершены'),
        ('Seeding database...', 'Начато заполнение базы'),
        ('Migrating database...', 'Начата миграция PostgreSQL'),
    ]:
        if marker in logs:
            print(message,file=sys.stderr)
            break
    for code in sorted(set(re.findall(r'\b(?:P[1-5]\d{3}|EACCES|ENOSPC|ECONNREFUSED|ENOMEM|ENOTFOUND|EAI_AGAIN|ERR_MODULE_NOT_FOUND)\b',logs))):
        print('Код из журнала:',code,file=sys.stderr)

def wait_panel(timeout=600):
    # Compose --wait can abort on a transient unhealthy state during cold starts.
    started = time.monotonic()
    report = 30
    while True:
        status, health, oom, restarts = run(
            'docker','inspect','--format',
            '{{.State.Status}} {{.State.Health.Status}} {{.State.OOMKilled}} {{.RestartCount}}',
            PANEL,capture=True).split()
        if status == 'running' and health == 'healthy':
            return
        if status != 'running' or oom == 'true' or int(restarts) >= 3:
            raise ValueError('Запуск панели прерван.')
        elapsed = int(time.monotonic() - started)
        if elapsed >= timeout:
            raise ValueError('Истекло время ожидания панели.')
        if elapsed >= report:
            print(f'Жду готовности панели ({health}), {elapsed} из {timeout} с.',flush=True)
            report = elapsed + 30
        time.sleep(5)

def deploy(root,state):
    compose(root,'config','--quiet')
    if not (root/'.pulled').exists():
        prepare_images(root,state)
        write(root/'.pulled','ok')
    up=('up','-d','--pull','never','--wait','--wait-timeout','240')
    if state['role']=='node':
        compose(root,*up,NODE)
        ready(state['port'])
        print('WardNode запущена. Проверьте статус в панели.')
        return
    if (root/'.initialized').exists() and 'remnawave-db-data' not in run('docker','volume','ls','-q',capture=True).splitlines():
        raise ValueError('Том БД отсутствует. Восстановите резервную копию.')
    try:
        compose(root,'up','-d','--pull','never',PANEL)
        wait_panel()
    except (subprocess.CalledProcessError,ValueError):
        try:
            panel_diagnostics()
        except (OSError,ValueError,TypeError,KeyError,subprocess.SubprocessError):
            pass
        raise ValueError('Готовность панели не подтверждена. Проверьте docker logs --tail 60 remnawave. '
                         'После устранения причины повторите установку с параметром panel. '
                         'Сохраните каталог и тома Docker.') from None
    ready(API_PORT)
    install_cli()
    first_admin(root,state,up)
    bootstrap(root,state)
    if state['sub']:
        compose(root,*up,SUB)
    if not state['external']:
        compose(root,*up,'caddy')
        https([state['panel']]+([state['sub']] if state['sub'] else []))
    else:
        print('Внешний HTTPS-прокси: панель 127.0.0.1:3000'+(', подписки 127.0.0.1:3010' if state['sub'] else ''))
    print('Панель: https://'+state['panel'])
    if state['sub']:
        print('Подписки: https://'+state['sub']+' (срок токена — 365 дней)')
    if state['address'] and (root/'node.json').exists():
        print('Передайте на сервер ноды по защищённому каналу:',root/'node.json')

def main():
    parser=argparse.ArgumentParser(prog='install.sh',description='Установка Wardwave на чистый сервер')
    parser.add_argument('role',choices=['panel','node'],nargs='?')
    parser.add_argument('--domain',help='Домен панели')
    parser.add_argument('--sub',help='Домен отдельной страницы подписок')
    parser.add_argument('--node-address',help='Адрес первой ноды на отдельном сервере')
    parser.add_argument('--port',type=int,help='Порт управления нодой (2222)')
    parser.add_argument('--node-file',type=Path,help='Файл node.json с сервера панели')
    parser.add_argument('--shape',help='Выделенный сетевой интерфейс WardNode')
    parser.add_argument('--external-proxy',action='store_true',help='Использовать существующий HTTPS-прокси')
    actions=parser.add_mutually_exclusive_group()
    actions.add_argument('--register-admin',action='store_true',help='Завершить открытую регистрацию в терминале')
    actions.add_argument('--install-cli',action='store_true',help='Только установить команду wardwave для существующей панели')
    actions.add_argument('--reset-admin',action='store_true',help='Повторная регистрация через встроенный Caddy')
    parser.add_argument('--diagnose',action='store_true',help='Показать состояние панели без изменений')
    parser.add_argument('--plan',action='store_true',help='Проверить конфигурацию без установки')
    args=parser.parse_args()
    if sys.version_info<(3,9):
        parser.error('Для установки нужен Python 3.9 или новее.')
    if not args.plan and os.geteuid()!=0:
        parser.error('Запустите от root или используйте --plan.')
    if args.install_cli and (args.role!='panel' or args.plan or args.diagnose or args.reset_admin):
        parser.error('Используйте panel --install-cli')
    if (args.reset_admin or args.register_admin) and (args.role!='panel' or args.plan or args.diagnose or not sys.stdin.isatty()):
        parser.error('Для управления администратором запустите panel в интерактивном терминале.')
    if args.diagnose:
        if args.role != 'panel' or args.plan:
            parser.error('Используйте panel --diagnose')
        panel_diagnostics()
        return
    role=args.role or (input('Роль [panel/node, по умолчанию panel]: ').strip() or 'panel')
    if role not in ('panel','node'):
        parser.error('Допустимые роли: panel, node.')
    if not args.plan and os.environ.get('DOCKER_HOST','unix://').split(':',1)[0]!='unix':
        parser.error('Установщик работает с локальным Docker Engine.')
    if role=='panel' and (args.node_file or args.shape):
        parser.error('--node-file и --shape применяются на сервере ноды.')
    if role=='node' and (args.domain or args.sub or args.node_address or args.external_proxy):
        parser.error('Параметры панели неприменимы к ноде.')
    root=Path('/opt/wardwave' if role=='panel' else '/opt/wardnode')
    marker=root/'.wardwave-install.json'
    if not args.plan:
        root.parent.mkdir(exist_ok=True,mode=0o755)
        lock=os.open(root.parent,os.O_RDONLY)
        fcntl.flock(lock,fcntl.LOCK_EX|fcntl.LOCK_NB)
    if not args.plan and (root.exists() or root.is_symlink()):
        if root.is_symlink() or root.stat().st_uid!=0 or root.stat().st_mode & 0o077 or not marker.is_file():
            raise ValueError(f'Каталог {root} не управляется установщиком или небезопасен. Файлы сохранены.')
        state=json.loads(marker.read_text())
        if state['role']!=role or any(value is not None and value!=state.get(k) for k,value in
           [('panel',args.domain),('sub',args.sub),('address',args.node_address),('port',args.port),('shape',args.shape)]) or (args.external_proxy and not state['external']):
            raise ValueError('Параметры отличаются от первой установки. Настройки сохранены.')
        for name in ['docker-compose.yml','.env']:
            if not (root/name).is_file():
                raise ValueError('Восстановите файл '+str(root/name)+' из копии.')
        print('Продолжаю с сохранёнными настройками:',root)
        if args.install_cli:
            install_cli()
            return
        if args.reset_admin or args.register_admin:
            if (args.reset_admin and not (root/'.initialized').exists()) or state['external']:
                parser.error('Требуется настроенная панель со встроенным Caddy.')
            state['reset_admin']=args.reset_admin
            state['register_admin']=args.register_admin
            manage_running_panel(root,state)
            return
        docker_setup()
        deploy(root,state)
        return
    if args.reset_admin or args.register_admin or args.install_cli:
        parser.error('Нет существующей установки.')
    state={'role':role,'external':args.external_proxy}
    if role=='panel':
        interactive=not args.domain
        panel=domain(args.domain or input('Домен панели: '))
        sub=args.sub or (input('Домен страницы подписок [Enter — встроенные ссылки]: ').strip() if interactive else '')
        target=args.node_address or (input('Адрес отдельной ноды [Enter — позже]: ').strip() if interactive else '')
        state.update(panel=panel,sub=domain(sub) if sub else '',address=address(target) if target else '',port=args.port or 2222)
        if panel==state['sub'] or (state['address'] and state['address'] in (panel,state['sub'])):
            raise ValueError('Для компонентов нужны разные адреса.')
        if args.port is not None and (not target or not 1<=args.port<=65535):
            raise ValueError('Для --port нужен --node-address и порт 1–65535.')
    else:
        if args.node_file:
            payload=json.loads(args.node_file.read_text())
            if args.port is not None and args.port!=payload['NODE_PORT']:
                raise ValueError('Не совпадает порт ноды.')
        else:
            key='a'*64 if args.plan else getpass.getpass('SECRET_KEY из панели: ').strip()
            payload={'NODE_PORT':args.port if args.port is not None else 2222,'SECRET_KEY':key}
        state.update(port=payload['NODE_PORT'],shape=args.shape)
    if not args.plan:
        docker_setup()
        preflight(state)
    with tempfile.TemporaryDirectory(dir=None if args.plan else root.parent,prefix='wardwave-') as tmp:
        stage=Path(tmp)/'config'
        stage.mkdir(mode=0o700)
        if role=='panel':
            panel_files(stage,state)
        else:
            node_files(stage,payload,state['shape'])
        write(stage/marker.name,json.dumps(state)+'\n')
        compose(stage,'config','--quiet')
        if args.plan:
            compose(stage,'config','--images')
            print('План проверен. Сервисы не запускались.')
            return
        stage.rename(root)
    deploy(root,state)

if __name__=='__main__':
    for key in ('POSTGRES_PASSWORD','COMPOSE_PROJECT_NAME','COMPOSE_FILE','COMPOSE_ENV_FILES'):
        os.environ.pop(key,None)
    try:
        main()
    except subprocess.TimeoutExpired as error:
        print(f'Нет ответа за {error.timeout} с. Проверьте free -h и timeout 10 docker ps.',file=sys.stderr)
        sys.exit(1)
    except KeyboardInterrupt:
        sys.exit(130)
    except (ValueError,OSError,KeyError,TypeError,EOFError,http.client.HTTPException,subprocess.CalledProcessError) as error:
        print('Установка остановлена:',error,file=sys.stderr)
        sys.exit(1)
PYTHON
)" "$@"
