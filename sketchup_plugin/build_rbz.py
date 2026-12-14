#!/usr/bin/env python3
"""Empacota e publica o MAVIC Executivo (mesmo resultado do build_rbz.ps1).

Uso:  python3 sketchup_plugin/build_rbz.py "O que mudou" [--obrigatoria]
Gera api/_privado/MAVIC_Executivo.rbz (só sai pela rota com login) e plugin/version.json.
Depois: commit + push. A Vercel publica e o plugin avisa a equipe ao abrir o SketchUp.
"""
import datetime, hashlib, json, os, re, sys, zipfile

AQUI = os.path.dirname(os.path.abspath(__file__))
RAIZ = os.path.dirname(AQUI)
RBZ = os.path.join(RAIZ, 'api', '_privado', 'MAVIC_Executivo.rbz')
JSON_PATH = os.path.join(RAIZ, 'plugin', 'version.json')


def versao_de(v):
    return tuple(int(x) for x in v.split('.'))


def main():
    args = [a for a in sys.argv[1:] if not a.startswith('--')]
    obrigatoria = '--obrigatoria' in sys.argv
    changelog = (args[0] if args else '').strip() or 'Melhorias e correções.'

    nucleo = open(os.path.join(AQUI, 'mavic_executivo.rb'), encoding='utf-8').read()
    m = re.search(r"VERSION\s*=\s*'([^']+)'", nucleo)
    if not m:
        sys.exit('VERSION não encontrada em mavic_executivo.rb')
    versao = m.group(1)

    if os.path.exists(JSON_PATH):
        atual = json.load(open(JSON_PATH, encoding='utf-8-sig')).get('version')
        if atual and versao_de(versao) <= versao_de(atual):
            sys.exit(f'A versão publicada já é v{atual}. Aumente a VERSION em mavic_executivo.rb.')

    os.makedirs(os.path.dirname(RBZ), exist_ok=True)
    os.makedirs(os.path.dirname(JSON_PATH), exist_ok=True)
    with zipfile.ZipFile(RBZ, 'w', zipfile.ZIP_DEFLATED) as z:
        z.write(os.path.join(AQUI, 'mavic_executivo.rb'), 'mavic_executivo.rb')
        for raiz, pastas, arquivos in os.walk(os.path.join(AQUI, 'mavic_executivo')):
            pastas.sort()
            for nome in sorted(arquivos):
                caminho = os.path.join(raiz, nome)
                z.write(caminho, os.path.relpath(caminho, AQUI).replace(os.sep, '/'))

    sha = hashlib.sha256(open(RBZ, 'rb').read()).hexdigest()
    dados = {
        'version': versao,
        'download_url': 'https://projetosmavic.vercel.app/api/plugin-download?plugin=executivo',
        'sha256': sha,
        'changelog': changelog,
        'mandatory': obrigatoria,
        'published_at': datetime.date.today().isoformat(),
    }
    with open(JSON_PATH, 'w', encoding='utf-8', newline='\n') as f:
        json.dump(dados, f, ensure_ascii=False, indent=4)
        f.write('\n')
    print(f'MAVIC Executivo v{versao} empacotado. SHA-256 {sha}')
    print('Agora: commit + push.')


if __name__ == '__main__':
    main()
