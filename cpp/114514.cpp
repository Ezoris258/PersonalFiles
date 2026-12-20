#include <bits/stdc++.h>
using namespace std;

using ll = long long;

// C++14 兼容的绝对值
ll absll(ll x)
{
    return x < 0 ? -x : x;
}

// C++14 兼容的 gcd
ll mygcd(ll a, ll b)
{
    a = absll(a);
    b = absll(b);
    while (b)
    {
        ll t = a % b;
        a = b;
        b = t;
    }
    return a;
}

struct Frac
{
    ll num, den; // den > 0

    Frac(ll n = 0, ll d = 1)
    {
        if (d < 0)
        {
            n = -n;
            d = -d;
        }
        ll g = mygcd(n, d);
        num = n / g;
        den = d / g;
    }
};

Frac addFrac(const Frac &a, const Frac &b)
{
    return Frac(a.num * b.den + b.num * a.den, a.den * b.den);
}

Frac subFrac(const Frac &a, const Frac &b)
{
    return Frac(a.num * b.den - b.num * a.den, a.den * b.den);
}

Frac mulFrac(const Frac &a, const Frac &b)
{
    return Frac(a.num * b.num, a.den * b.den);
}

Frac divFrac(const Frac &a, const Frac &b)
{
    return Frac(a.num * b.den, a.den * b.num);
}

bool isZero(const Frac &a)
{
    return a.num == 0;
}

struct Expr
{
    string s;
    Frac val;
    int prio; // 3: 数字叶子, 1: +/-, 2: */
};

const string S = "114514";
const int N = 6;

vector<Expr> memo[N + 1][N + 1];
bool done[N + 1][N + 1];

const vector<Expr> &dfs(int l, int r)
{
    if (done[l][r])
        return memo[l][r];
    done[l][r] = true;

    auto &res = memo[l][r];
    unordered_map<string, Expr> mp;

    // 整个区间拼成一个数字
    string numStr = S.substr(l, r - l);
    if (!(numStr.size() > 1 && numStr[0] == '0'))
    {
        ll v = stoll(numStr);
        mp.emplace(numStr, Expr{numStr, Frac(v, 1), 3});
    }

    // 枚举根运算符，把区间分成左右两部分
    for (int mid = l + 1; mid < r; ++mid)
    {
        const auto &L = dfs(l, mid);
        const auto &R = dfs(mid, r);

        for (const auto &le : L)
        {
            for (const auto &re : R)
            {
                for (char op : string("+-*/"))
                {
                    Frac val;
                    int prio;

                    if (op == '+')
                    {
                        val = addFrac(le.val, re.val);
                        prio = 1;
                    }
                    else if (op == '-')
                    {
                        val = subFrac(le.val, re.val);
                        prio = 1;
                    }
                    else if (op == '*')
                    {
                        val = mulFrac(le.val, re.val);
                        prio = 2;
                    }
                    else
                    {
                        if (isZero(re.val))
                            continue;
                        val = divFrac(le.val, re.val);
                        prio = 2;
                    }

                    string ls, rs;

                    // 左子表达式：左结合，同优先级不加括号
                    if (le.prio == 3 || le.prio > prio)
                    {
                        ls = le.s;
                    }
                    else if (le.prio < prio)
                    {
                        ls = "(" + le.s + ")";
                    }
                    else
                    {
                        ls = le.s;
                    }

                    // 右子表达式：左结合，同优先级必须加括号
                    if (re.prio == 3 || re.prio > prio)
                    {
                        rs = re.s;
                    }
                    else if (re.prio < prio)
                    {
                        rs = "(" + re.s + ")";
                    }
                    else
                    {
                        rs = "(" + re.s + ")";
                    }

                    string expr = ls + op + rs;

                    // 同一表达式字符串只保留一次
                    if (mp.find(expr) == mp.end())
                    {
                        mp.emplace(expr, Expr{expr, val, prio});
                    }
                }
            }
        }
    }

    res.reserve(mp.size());
    for (auto &kv : mp)
    {
        res.push_back(kv.second);
    }
    return res;
}

int main()
{
    ios::sync_with_stdio(false);
    cin.tie(nullptr);

    ll answer = 0;

    // 等号位置 k：S[0..k) = S[k..N)
    for (int k = 1; k < N; ++k)
    {
        const auto &L = dfs(0, k);
        const auto &R = dfs(k, N);

        map<pair<ll, ll>, vector<string>> leftMap, rightMap;

        for (const auto &e : L)
        {
            leftMap[{e.val.num, e.val.den}].push_back(e.s);
        }
        for (const auto &e : R)
        {
            rightMap[{e.val.num, e.val.den}].push_back(e.s);
        }

        for (auto &kv : leftMap)
        {
            auto it = rightMap.find(kv.first);
            if (it != rightMap.end())
            {
                answer += (ll)kv.second.size() * (ll)it->second.size();
            }
        }
    }

    cout << answer << '\n';
    return 0;
}