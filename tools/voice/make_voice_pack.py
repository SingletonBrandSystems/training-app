"""Builds voice/: every line the Train app can speak, recorded with Kokoro (open-weights TTS).

Usage (from the repo root):
  pip install kokoro-onnx soundfile
  # model files: github.com/thewh1teagle/kokoro-onnx/releases (model-files-v1.0)
  python tools/voice/make_voice_pack.py --model kokoro-v1.0.int8.onnx --voices voices-v1.0.bin [--voice af_heart]

Re-run after changing exercises or the weekly plan in index.html: only new lines are recorded.
The app downloads voice/manifest.json and any new clips from GitHub Pages.
Keep lines generic: this folder is public, so nothing personal or health-related goes in it.
"""
import argparse, hashlib, json, os, re, subprocess, sys, tempfile
import numpy as np, soundfile as sf

ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), '..', '..'))
OUT = os.path.join(ROOT, 'voice')
SR = 24000

def norm(t):
    t = t.replace('\u2019', "'").replace('\u2013', '-').strip().lower()
    t = re.sub(r'\s+', ' ', t)
    return t.rstrip('.!?:').strip()

# How some written names should be spoken.
SPEAK = [('90°', '90 degrees'), ('PAILS/RAILS', 'pails and rails'), ('calf-raise', 'calf raise')]
def spoken(t):
    for a, b in SPEAK: t = t.replace(a, b)
    return t

# Nudge lines (the app fills {title}, {n}, {block}); keep in step with Shared/Nudges.swift keys.
LINES = {
    'greet_am': 'Good morning.',
    'greet_mid': 'Quick check in.',
    'greet_pm': 'Evening check in.',
    'today': 'Today is {title}.',
    'plan_1': 'You have 1 block on the plan.',
    'plan_n': 'You have {n} blocks on the plan.',
    'first': 'First up, {block}.',
    'left_1': 'You have 1 block left today.',
    'left_n': 'You have {n} blocks left today.',
    'next': 'Next up, {block}.',
    'still': 'Still to do.',
    'item': '{Block}.',
    'mcheck': 'Start with your morning check. It takes thirty seconds.',
    'push': 'Even ten minutes counts.',
}
BLOCKS = {'walk': 'a {min} minute treadmill walk', 'tendon': 'tendon holds', 'primer': 'the tendon primer',
          'back': 'back and hips holds', 'lift': 'your three supported lifts', 'rehab': 'foot and soleus rehab',
          'review': 'the Sunday check-in'}
TONES = {'count': [(880, .09)], 'restcount': [(620, .09)], 'end': [(1040, .75)], 'restend': [(780, .75)],
         'go': [(660, .12), (990, .18)]}

def phrases(data):
    EX, BL, PLAN = data['EX'], data['BL'], data['PLAN']
    out = set()
    steps = ['treadmill walk', 'wrap up']
    for e in EX.values():
        steps.append(e['n'])
        if e.get('side'):
            steps += [e['n'] + ', left side', e['n'] + ', right side']
    for s in steps:
        out |= {s, 'Next, ' + s, 'Next up, ' + s, 'Done. Next, ' + s}
    out |= {'Done', 'Go', 'Walk started', 'Ready', 'Up', 'Down', 'Testing', 'Target reached',
            'Three, two, one, go', 'Rest 30 seconds', 'Rest 1 minute'}
    out |= {f'Rest {n} seconds' for n in (5, 10, 15, 20, 25, 30, 40, 45, 50, 60, 90)}
    out |= {f'Rest {n} minutes' for n in (2, 3, 4, 5)}
    out |= {str(n) for n in range(1, 31)}
    walks = set(range(5, 65, 5))
    for p in PLAN:
        for b in p['b']:
            if isinstance(b, list): walks.add(int(b[1]))
    out |= {f'{n} minutes' for n in walks}
    # nudges
    blocks = []
    for k, b in BL.items():
        if k == 'walk': blocks += [BLOCKS['walk'].format(min=n) for n in sorted(walks)]
        else: blocks.append(BLOCKS.get(k, b['n'].lower()))
    for k, l in LINES.items():
        if '{title}' in l: out |= {l.format(title=p['t']) for p in PLAN}
        elif '{n}' in l: out |= {l.format(n=n) for n in range(2, 9)}
        elif '{block}' in l: out |= {l.format(block=b) for b in blocks}
        elif '{Block}' in l: out |= {l.format(Block=b[0].upper() + b[1:]) for b in blocks}
        else: out.add(l)
    return out

def tone(parts):
    chunks = []
    for f, d in parts:
        t = np.arange(int(SR * d)) / SR
        env = np.minimum(1, np.minimum(t / .01, (d - t) / .04).clip(0))
        chunks.append(.5 * env * np.sin(2 * np.pi * f * t))
    return np.concatenate(chunks + [np.zeros(int(SR * .05))]).astype(np.float32)

def encode(audio, path):
    with tempfile.NamedTemporaryFile(suffix='.wav') as w:
        sf.write(w.name, audio, SR)
        subprocess.run(['ffmpeg', '-loglevel', 'error', '-y', '-i', w.name, '-ac', '1', '-c:a', 'aac', '-b:a', '48k', path], check=True)

def main():
    ap = argparse.ArgumentParser()
    ap.add_argument('--model', required=True); ap.add_argument('--voices', required=True)
    ap.add_argument('--voice', default=None); ap.add_argument('--speed', type=float, default=1.0)
    a = ap.parse_args()
    data = json.loads(subprocess.check_output(['node', os.path.join(ROOT, 'tools/voice/extract.js'), os.path.join(ROOT, 'index.html')]))
    mpath = os.path.join(OUT, 'manifest.json')
    old = json.load(open(mpath)) if os.path.exists(mpath) else {'version': 0, 'clips': {}}
    voice = a.voice or old.get('voice') or 'af_heart'
    keep = old['clips'] if old.get('voice') == voice and old.get('speed', 1.0) == a.speed else {}
    from kokoro_onnx import Kokoro
    k = Kokoro(a.model, a.voices)
    os.makedirs(os.path.join(OUT, 'clips'), exist_ok=True)
    clips, made = {}, 0
    for p in sorted(phrases(data), key=norm):
        key = norm(p)
        if key in clips: continue
        name = 'clips/' + hashlib.sha1(f'{voice}|{a.speed}|{key}'.encode()).hexdigest()[:16] + '.m4a'
        if keep.get(key) == name and os.path.exists(os.path.join(OUT, name)):
            clips[key] = name; continue
        audio, sr = k.create(spoken(p if p[-1] in '.!?' else p + '.'), voice=voice, speed=a.speed, lang='en-us')
        assert sr == SR
        encode(audio, os.path.join(OUT, name)); clips[key] = name; made += 1
        print(f'{made:4d} {p}', file=sys.stderr)
    for t, parts in TONES.items():
        name = f'clips/tone-{t}.m4a'
        if not os.path.exists(os.path.join(OUT, name)): encode(tone(parts), os.path.join(OUT, name))
        clips['~tone.' + t] = name
    used = set(clips.values())
    for f in os.listdir(os.path.join(OUT, 'clips')):
        if 'clips/' + f not in used: os.remove(os.path.join(OUT, 'clips', f))
    changed = made or set(clips) != set(old['clips'])
    man = {'version': old['version'] + (1 if changed else 0), 'voice': voice, 'speed': a.speed,
           'lines': LINES, 'blocks': BLOCKS, 'clips': clips}
    json.dump(man, open(mpath, 'w'), indent=0, sort_keys=True)
    print(f'{len(clips)} clips, {made} new, version {man["version"]}', file=sys.stderr)

if __name__ == '__main__':
    main()
