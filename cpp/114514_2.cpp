#include <bits/stdc++.h>
using namespace std;

long long mygcd(long long a, long long b)
{
    a = llabs(a);
    b = llabs(b);
    while (b)
    {
        long long t = a % b;
        a = b;
        b = t;
    }
    return a;
}

struct Frac
{
    long long num, den; // den > 0，且已约分

    Frac(long long n = 0, long long d = 1)
    {
        if (d < 0)
        {
            n = -n;
            d = -d;
        }
        long long g = mygcd(n, d);
        if (g == 0)
            g = 1;
        num = n / g;
        den = d / g;
    }
};

Frac add(const Frac &a, const Frac &b)
{
    return Frac(a.num * b.den + b.num * a.den, a.den * b.den);
}

Frac sub(const Frac &a, const Frac &b)
{
    return Frac(a.num * b.den - b.num * a.den, a.den * b.den);
}

Frac mul(const Frac &a, const Frac &b)
{
    return Frac(a.num * b.num, a.den * b.den);
}

Frac divide(const Frac &a, const Frac &b)
{
    return Frac(a.num * b.den, a.den * b.num);
}

int PREC[256];

struct Node
{
    string expr;
    Frac val;
    int prec;
};

const string S = "114514";
int n;

map<pair<int, int>, vector<Node>> memo;

const vector<Node> &gen(int l, int r)
{
    auto key = make_pair(l, r);
    auto it = memo.find(key);
    if (it != memo.end())
        return it->second;

    map<string, Node> res;

    // 整个区间拼接成一个数字
    string text = S.substr(l, r - l);
    if (text.size() == 1 || text[0] != '0')
    {
        long long v = stoll(text);
        res[text] = Node{text, Frac(v, 1), 3};
    }

    // 枚举切分点
    for (int k = l + 1; k < r; k++)
    {
        const auto &lefts = gen(l, k);
        const auto &rights = gen(k, r);

        for (const auto &L : lefts)
        {
            for (const auto &R : rights)
            {
                for (char op : string("+-*/"))
                {
                    Frac v;
                    bool ok = true;

                    if (op == '+')
                    {
                        v = add(L.val, R.val);
                    }
                    else if (op == '-')
                    {
                        v = sub(L.val, R.val);
                    }
                    else if (op == '*')
                    {
                        v = mul(L.val, R.val);
                    }
                    else
                    {
                        if (R.val.num == 0)
                        {
                            ok = false;
                        }
                        else
                        {
                            v = divide(L.val, R.val);
                        }
                    }

                    if (!ok)
                        continue;

                    int p = PREC[(unsigned char)op];
                    string ls = L.expr;
                    string rs = R.expr;

                    // 左结合：左子同优先级不加括号，右子同优先级加括号
                    if (L.prec < p)
                        ls = "(" + ls + ")";
                    if (R.prec <= p)
                        rs = "(" + rs + ")";

                    string expr = ls + op + rs;

                    if (!res.count(expr))
                    {
                        res[expr] = Node{expr, v, p};
                    }
                }
            }
        }
    }

    vector<Node> result;
    result.reserve(res.size());
    for (auto &kv : res)
    {
        result.push_back(move(kv.second));
    }

    auto inserted = memo.emplace(key, move(result));
    return inserted.first->second;
}

int main()
{
    ios::sync_with_stdio(false);
    cin.tie(nullptr);

    PREC[(unsigned char)'+'] = 1;
    PREC[(unsigned char)'-'] = 1;
    PREC[(unsigned char)'*'] = 2;
    PREC[(unsigned char)'/'] = 2;

    n = S.size();

    set<string> answers;

    // 等号只能放在相邻数字之间
    for (int cut = 1; cut < n; cut++)
    {
        const auto &lefts = gen(0, cut);
        const auto &rights = gen(cut, n);

        // 按有理数值分组
        map<pair<long long, long long>, vector<string>> lg, rg;

        for (const auto &node : lefts)
        {
            lg[{node.val.num, node.val.den}].push_back(node.expr);
        }
        for (const auto &node : rights)
        {
            rg[{node.val.num, node.val.den}].push_back(node.expr);
        }

        // 左右两边值相同则配对
        for (const auto &kv : lg)
        {
            auto it = rg.find(kv.first);
            if (it == rg.end())
                continue;

            for (const auto &le : kv.second)
            {
                for (const auto &re : it->second)
                {
                    answers.insert(le + "=" + re);
                }
            }
        }
    }

    for (const auto &s : answers)
    {
        cout << s << '\n';
    }

    return 0;
}