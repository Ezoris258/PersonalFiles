import { readFileSync, writeFileSync } from 'node:fs';
import { join } from 'node:path';

const dir = import.meta.dirname;
const doc = readFileSync(join(dir, 'doc.md'), 'utf8');
const lines = doc.split(/\r?\n/);
const find = (prefix) => {
  const hits = lines.map((line, i) => ({ line, no: i + 1 })).filter((x) => x.line.startsWith(prefix));
  if (hits.length !== 1) throw new Error(`Expected one line starting with ${JSON.stringify(prefix)}, got ${hits.length}`);
  return hits[0].no;
};

const roadmap = (() => {
  const steps = [
    ['01', '核对题面', '有哪些隐含假设？'],
    ['02', '估一遍范围', '最坏情况有多大？'],
    ['03', '找小反例', '哪份输入会出错？'],
    ['04', '只改一处', '这次验证了什么？'],
  ];
  const xs = [4, 184, 364, 544];
  const out = [
    '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 720 138" width="100%" style="max-width:760px" role="img" aria-label="WA 排查路线：核对题面、估一遍范围、找小反例、只改一处">',
  ];
  steps.forEach(([num, title, question], i) => {
    const x = xs[i];
    out.push(`  <g>`);
    out.push(`    <line x1="${x}" y1="24" x2="${x + 172}" y2="24" stroke="currentColor" stroke-opacity=".16" stroke-width="1"/>`);
    out.push(`    <circle cx="${x + 20}" cy="24" r="18" fill="var(--accent)"/>`);
    out.push(`    <text x="${x + 20}" y="29" text-anchor="middle" style="font-family:var(--font-mono);font-weight:600" font-size="13" fill="var(--accent-on)">${num}</text>`);
    out.push(`    <text x="${x}" y="78" style="font-family:var(--font-serif);font-weight:600" font-size="24" fill="currentColor">${title}</text>`);
    out.push(`    <text x="${x}" y="109" style="font-family:var(--font-sans)" font-size="14" fill="currentColor" fill-opacity=".68">${question}</text>`);
    out.push(`  </g>`);
    if (i < steps.length - 1) {
      out.push(`  <path d="M ${x + 40} 24 H ${x + 173}" stroke="var(--accent)" stroke-opacity=".5" stroke-width="1.5"/>`);
      out.push(`  <path d="M ${x + 171} 19 L ${x + 179} 24 L ${x + 171} 29 Z" fill="var(--accent)" fill-opacity=".7"/>`);
    }
  });
  out.push('</svg>');
  return out.join('\n');
})();

const annotations = {
  meta: {
    title: '先别急着改代码',
    author: 'DeepSeek',
    date: '2026.12.17',
    reading_time: '约 6 分钟',
    tags: ['算法竞赛', '调试'],
    subtitle: '一次 WA 之后的排查手册',
    lang: null,
    theme: 'indigo-porcelain',
  },
  upgrades: [
    {
      type: 'highlight',
      line: find('**先找出第一处分歧'),
      label: '排查的起点',
    },
    {
      type: 'embed',
      line: find('## 把题面拆成能核对的条件'),
      label: 'ROUTE MAP / 排查路线',
      svg: roadmap,
      caption: '四个问题，把“哪里错了”变成可以逐一验证的小问题。',
    },
    {
      type: 'checklist',
      lines: ['- 输入：', '- 输出：', '- 范围：', '- 假设：'].map(find),
    },
    {
      type: 'aside',
      line: find('## 用暴力找一个小反例'),
      title: '动笔前，先代最大值',
      text: '把题目允许的最大 n 和最大 a[i] 代进去，算算这个变量最坏能到多少。常见实现里，int 最大约为 2.1×10⁹，long long 约为 9.2×10¹⁸。样例只是输入的一份样本，不是数据范围。',
    },
    {
      type: 'def-card',
      lines: [find('> **最小反例')],
    },
    {
      type: 'process',
      lines: [find('1. 写一份慢解法'), find('2. 让两个程序对答案'), find('3. 把输入缩到最小'), find('4. 对着反例手算')],
      items: [
        {
          title: '写一份慢解法',
          desc: '枚举所有可能，或者用最朴素的循环。先不管它会不会超时，只确认它在小输入上确实按题意计算。',
        },
        {
          title: '让两个程序对答案',
          desc: '写一个简单的数据生成器，从小规模开始反复调用两份程序。输出一旦不同，就保存这一份输入和两边的输出。',
        },
        {
          title: '把输入缩到最小',
          desc: '试着删掉一个元素，或把某个数改小。只要分歧还在，就保留新输入，继续缩到几行就能手算的规模。',
        },
        {
          title: '对着反例手算',
          desc: '按题意一步步写下正确答案，再记录程序的关键变量。比较两边从哪一步开始不一样，你就找到了要查的那段代码。',
        },
      ],
    },
    {
      type: 'checklist',
      lines: [
        find('- 改之前，留下能复现错误'),
        find('- 一次只验证一个假设'),
        find('- 修好后，重跑样例'),
        find('- 看到 AC 后'),
      ],
    },
    {
      type: 'summary-card',
      line: find('下一次看到 WA'),
      label: '下次 WA，照着做',
      items: [
        { title: '核对题面', desc: '输入、输出、范围和隐含假设，逐项与题意对照。' },
        { title: '估一遍范围', desc: '代入最大数据，检查变量类型和中间表达式是否装得下。' },
        { title: '找最小反例', desc: '用暴力和小规模数据，把分歧缩到能手算。' },
        { title: '一次改一处', desc: '验证一个假设，改完重跑样例、反例和随机数据。' },
      ],
    },
  ],
};

writeFileSync(join(dir, 'annotations.json'), JSON.stringify(annotations, null, 2) + '\n', 'utf8');
console.log(`Wrote annotations.json: ${annotations.upgrades.length} upgrade entries; source has ${lines.length} lines.`);
