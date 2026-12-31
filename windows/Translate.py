"""Tailnet 中文. Private stdin/stdout worker. Inference is entirely local."""
import os
import sys

def local_only(event, args):
    if event.startswith("socket.") or event in ("subprocess.Popen", "os.system", "os.startfile"):
        raise PermissionError("Local translation only")
sys.addaudithook(local_only)
sys.dont_write_bytecode = True
for key, value in (("OPENBLAS_NUM_THREADS", "1"), ("OMP_NUM_THREADS", "3"),
                   ("OMP_WAIT_POLICY", "PASSIVE"), ("KMP_BLOCKTIME", "0"), ("CT2_VERBOSE", "0")):
    os.environ[key] = value

import re
import json
from pathlib import Path
import ctranslate2 as ct
import sentencepiece as sp

base = Path(__file__).resolve().parent / "Engine"
tokenizer = sp.SentencePieceProcessor(model_file=str(base / "sentencepiece.model"))
engine = ct.Translator(str(base / "model"), device="cpu", compute_type="int8",
                       intra_threads=3, inter_threads=1)
# Domain terminology only. Unknown messages still go through the translation model.
phrases = {
    "exit node":"出口节点", "exit nodes":"出口节点", "subnet router":"子网路由器",
    "subnet routers":"子网路由器", "subnet routes":"子网路由", "subnet route":"子网路由",
    "route advertisement":"路由发布", "advertising routes":"发布路由", "advertise routes":"发布路由",
    "advertised routes":"已发布的路由", "routing table":"路由表", "route manager":"路由管理器",
    "peer relay":"设备中继", "relay node":"中继节点", "relay link":"中继链路",
    "relay connection":"中继连接", "relay configuration":"中继配置", "backup relay":"备用中继",
    "relay server":"中继服务器", "relay servers":"中继服务器", "relays":"中继", "relay":"中继",
    "control server":"控制服务器", "coordination server":"协调服务器", "control service":"控制服务",
    "control plane":"控制平面", "device key":"设备密钥", "node key":"节点密钥",
    "auth key":"认证密钥", "authentication key":"认证密钥", "private key":"私钥", "public key":"公钥",
    "key expiry":"密钥到期", "key expiration":"密钥到期", "access control list":"访问控制列表",
    "dns resolver":"DNS 解析器", "dns servers":"DNS 服务器", "dns server":"DNS 服务器",
    "dns configuration":"DNS 配置", "dns settings":"DNS 设置", "dns queries":"DNS 查询",
    "network settings":"网络设置", "network extension":"网络扩展", "network adapter":"网络适配器",
    "network interface":"网络接口", "network interfaces":"网络接口", "private network":"专用网络",
    "encrypted connection":"加密连接", "secure connection":"安全连接", "direct connection":"直连",
    "derp region":"DERP 区域", "derp server":"DERP 服务器", "derp relay":"DERP 中继",
    "file transfer":"文件传输", "file transfers":"文件传输", "system proxy":"系统代理",
    "proxy server":"代理服务器", "admin console":"管理控制台", "tailnet lock":"Tailnet 锁",
    "traffic":"流量", "network policy":"网络策略", "network map":"网络映射", "network administrator":"网络管理员",
    "another application":"另一个应用", "another app":"另一个应用", "a different app":"另一个应用",
    "quit it":"退出该应用", "quit it and try again":"退出该应用后重试", "quit the app":"退出应用", "exit the app":"退出应用",
    "the operation":"此操作", "network connection":"网络连接", "proxy":"代理", "waking from sleep":"从睡眠状态唤醒", "peer":"对端设备", "peers":"对端设备", "packet loss":"丢包",
    "outbound connections":"传出连接", "incoming connections":"传入连接",
    "re-authentication":"重新认证", "two-factor authentication":"双重认证",
    "connection timeout":"连接超时", "connection timed out":"连接超时",
    "tailnet":"Tailnet", "tailnets":"Tailnet", "tailscale":"Tailscale", "tailscaled":"tailscaled",
    "taildrop":"Taildrop", "magicdns":"MagicDNS", "wireguard":"WireGuard", "funnel":"Funnel",
    "wi-fi":"Wi-Fi", "sign-in":"登录", "log-in":"登录", "always-on":"始终在线", "built-in":"内置", "macos":"macOS", "windows":"Windows", "linux":"Linux", "ios":"iOS",
    "android":"Android", "ipv4":"IPv4", "ipv6":"IPv6", "localhost":"localhost"
}
term = "|".join(map(re.escape, sorted(phrases, key=len, reverse=True)))
# A protected span is restored only if it occurs exactly once. Model guesses are discarded.
special = re.compile(
    r'(?P<literal>'
    r'\[已隐藏[^\]\r\n]{1,18}\]|(?:[a-zA-Z][a-zA-Z0-9+.-]*://|www\.)[^\s<>"，。]+(?<![.,;!?)])'
    r'|(?<!\w)[a-zA-Z]:\\(?:[^\\\s:*?"<>|]+\\)*[^\\\s:*?"<>|]+(?<![.,;!?)])'
    r'|(?<!\w)(?:/[\w@+.-]+){2,}(?<!\.)|--[a-zA-Z][\w-]*(?:=\S+)?'
    r'|[A-Za-z0-9_.+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}'
    r'|(?:\[)?(?:[a-fA-F0-9]{0,4}:){2,7}[a-fA-F0-9]{0,4}(?:%[\w.-]+)?(?:\](?::[0-9]+)?)?(?:/\d+)?'
    r'|(?<![\w.])(?:[a-zA-Z0-9_-]+\.)+[A-Za-z0-9_-]+(?::[0-9]+)?(?:/\d+)?'
    r'|(?<!\w)(?:0[xX][0-9a-fA-F]+|[vV]?\d+(?:[.:-]\d+)*(?:\s?(?:%|[kMGT]?B/s|[kMGT]?B|ms|µs|s|h|m))?)(?!\w)'
    r'|(?<!\w)(?!(?i:sign-in|log-in|always-on|built-in|re-authentication|two-factor authentication)\b)[A-Za-z0-9_]+(?:[-_][A-Za-z0-9_]+)+\b'
    r'|["“‘\x60][^"”’\x60\n]{1,100}["”’\x60]|(?<!\w)\'[^\n\']{1,100}\'(?!\w)'
    r'|[\u3400-\u9fff]+)'
    r'|(?P<word>(?i:\b(?:'+term+r')\b))'
    r'|(?P<identifier>\b(?:[A-Z]{2,}[a-zA-Z0-9]*|[A-Za-z]*[a-z][A-Z][a-zA-Z0-9]*|'
    r'[A-Za-z]+\d+[A-Za-z0-9]*|[0-9a-f]{8,})\b)'
)
chinese = re.compile(r'[\u3400-\u9fff]')
def normalize(text):
    text = text.replace('▁',' ').strip()
    text = re.sub(r'\s+','',text)
    text = text.translate(str.maketrans('.,!?:;()', '。，！？：；（）'))
    for before, after in (
        ('计算机醒来','计算机唤醒'),('电脑醒来','电脑唤醒'),('电脑苏醒','电脑唤醒'),('系统醒来','系统唤醒'),
        ('从睡眠中醒来','从睡眠状态唤醒'),('从休眠中醒来','从休眠状态唤醒'),
        ('广告路线','发布路由'),('广告路由','发布路由'),('宣传路线','发布路由'),
        ('交通','流量'),('继电器','中继'),('中继器','中继'),('答复','响应'),('回应','响应'),
        ('（错误的Q','（错误Q'),('错误代码为为','错误代码为'),('睡觉时','处于睡眠状态时'),('睡醒后','唤醒后'),('太老了','已过期'),('停运Q','停止Q'),
        ('无法联系到','无法联系'),('请再试一次','请重试'),('试再试','重试'),
        ('请稍后再试一次','请稍后重试'),('重新尝试','重试'),('已满了','已满'),('磁盘是满的','磁盘已满'),('意想不到的问题','意外问题'),('出乎意料的问题','意外问题')):
        text=text.replace(before,after)
    return text

def infer(batch):
    if not batch:
        return []
    inputs = [tokenizer.encode(s,out_type=str) for s in batch]
    results = engine.translate_batch(inputs,beam_size=3,max_decoding_length=160,
                                     repetition_penalty=1.08,disable_unk=True)
    return [normalize(tokenizer.decode(o.hypotheses[0])) for o in results]

def segment(line):
    # Split only at unprotected boundaries. Keep notice payloads bounded.
    for section in re.split(r'(?<=[.!?;])\s+|\r?\n+',line.strip()):
        section=section.strip()
        while len(section)>300:
            pos=section.rfind(' ',0,290)
            if pos<1: pos=section.find(' ',290)
            if pos<1: break
            yield section[:pos]
            section=section[pos:].strip()
        if section: yield section

def protect(line):
    pieces=[]
    last=0
    for m in special.finditer(line):
        value=m.group()
        pieces.extend((line[last:m.start()], phrases[value.lower()] if m.lastgroup=="word" else value))
        last=m.end()
    pieces.append(line[last:])
    return pieces

def marked(parts,pattern):
    return ''.join(pattern.format(i//2+1) if i%2 else s for i,s in enumerate(parts))

def restore(translated,parts,pattern):
    regex = re.compile(re.escape(pattern).replace(r'\{\}',r'(\d{1,4})'),re.I)
    numbers=[int(m.group(1)) for m in regex.finditer(translated)]
    if sorted(numbers)!=list(range(1,len(parts)//2+1)):
        return None
    remaining=regex.sub('',translated)
    if re.search(r'\d|QW|[a-z]{5,}[-=]|(?:原始内容|原文).*存档|[Ww]ikipedia|日期值（帮助）|(.{3,16})\1\1',remaining):
        return None
    return regex.sub(lambda m:parts[2*int(m.group(1))-1],translated)

def translate(line):
    line=line.strip()
    if not line or len(line)>4096: return ''
    sentences=list(segment(line))
    if len(sentences)>64: return ''
    out=[]
    for sentence in sentences:
        parts=protect(sentence)
        text=''.join(parts[::2])
        if not re.search(r'[a-zA-Z]{2,}',text):
            out.append(''.join(parts).replace('重试.','重试。').replace('超时.','超时。'))
            continue
        value=None
        for pattern in ('QW{}ZX','Q{}Q'):
            source=marked(parts,pattern)
            if len(source)>440: break
            guess=infer([source])[0]
            value=restore(guess,parts,pattern)
            if value and chinese.search(value): break
            value=None
            if len(parts)==1: break
        if not value:
            # A lost, duplicated or garbled identifier must never be guessed.
            indices=[i for i in range(0,len(parts),2) if re.search('[A-Za-z]{2,}',parts[i])]
            if len(indices)>24: return ''
            for i,v in zip(indices,infer([parts[i] for i in indices])):
                if not chinese.search(v) or restore(v,[''],'QW{}ZX') is None:
                    return ''
                parts[i]=v.rstrip('。') if i<len(parts)-1 else v
            value=''.join(parts)
        if sentence[-1] in '.!?' and not value.endswith(('。','！','？','.','!','?')):
            value+='。'
        out.append(value)
    result='\n'.join(out)
    for before,after in (('出口节点型','出口节点 '), ('流量被封锁','流量已被阻止'),
                          ('是使用这个连接','正在使用此连接'),('停止了发布路由','停止发布路由'),
                          ('已经已过期','已过期'),('在处于睡眠状态时','处于睡眠状态时'), ('退出该应用和重试','退出该应用后重试'),('退出该应用并重试','退出该应用后重试')):
        result=result.replace(before,after)
    result=re.sub(r'(?<=[\u3400-\u9fff])(?=[A-Za-z0-9])|(?<=[A-Za-z0-9])(?=[\u3400-\u9fff])|(?<=HTTP)(?=\d{3}\b)', ' ', result)
    if result==line or not chinese.search(result): return ''
    for match in special.finditer(line):
        if match.lastgroup!='word' and match.group() not in result:
            return ''
    return result

def serve():
    for raw in sys.stdin.buffer:
        try:
            if len(raw)>40000: raise ValueError()
            msg=json.loads(raw.decode('utf-8-sig'))
            value=translate(msg) if isinstance(msg,str) else ''
            result={'ok':bool(value),'zh':value}
        except Exception:
            result={'ok':False,'zh':''}
        sys.stdout.write(json.dumps(result,ensure_ascii=True)+'\n')
        sys.stdout.flush()
        del raw, result
        msg=value=None

if __name__=='__main__':
    serve()
