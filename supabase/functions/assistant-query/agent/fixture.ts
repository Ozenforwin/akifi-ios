// An invented person for the tests and the eval (eval/): ten months of
// records, two people, two currencies. Nothing here is a real user's.
import { addMonths, daysInMonth, monthStart } from './dates.ts';
import { type AgentTx, type FinanceData, ME } from './types.ts';

export const TODAY = '2026-12-11';
const USD = 80;

type Row = [day: number, category: string, amount: number, note?: string, person?: string, account?: string];

/** The same every month, so that sums can be checked in one's head. */
const EVERY_MONTH: Row[] = [
  [1, 'Жильё', 60000, 'Аренда квартиры'],
  [3, 'Продукты', 4200, 'Пятёрочка'],
  [6, 'Кофе', 350, 'Старбакс'],
  [8, 'Транспорт', 650, 'Яндекс Такси'],
  [9, 'Подписки', 1200, 'Netflix'],
  [10, 'Ресторан', 2800, 'Ужин'],
  [12, 'Продукты', 5100, 'ВкусВилл', 'Катя', 'Семейный'],
  [15, 'Кофе', 420, 'Старбакс'],
  [17, 'Транспорт', 900, 'Аренда байка'],
  [19, 'Ресторан', 3600, 'Обед', 'Катя', 'Семейный'],
  [22, 'Продукты', 6300, 'Перекрёсток'],
  [25, 'Транспорт', 550, 'Яндекс Такси'],
  [27, 'Ресторан', 4100, 'Ужин с друзьями'],
];

/** What made each month different. */
const SPECIAL: Record<string, Row[]> = {
  '2026-04': [[14, 'Здоровье', 18500, 'Стоматолог']],
  '2026-06': [[20, 'Путешествия', 96000, 'Билеты в Турцию'], [21, 'Путешествия', 74000, 'Отель']],
  '2026-08': [[5, 'Одежда', 15900, 'Кроссовки'], [12, 'Дети', 20000, 'Школьная форма']],
  '2026-10': [[18, 'Здоровье', 7400, 'Анализы']],
  '2026-11': [[24, 'Техника', 89990, 'Айфон'], [13, 'Дети', 6000, 'Секция']],
  '2026-12': [[7, 'Техника', 42000, 'Наушники и чехол'], [10, 'Дети', 3500, 'Подарок']],
};

const SALARY: Record<string, number> = {
  '2026-03': 180000, '2026-04': 180000, '2026-05': 180000, '2026-06': 200000,
  '2026-07': 200000, '2026-08': 200000, '2026-09': 200000, '2026-10': 200000, '2026-11': 200000,
};

/** Freelance in dollars, on the dollar account. */
const FREELANCE: Record<string, number> = { '2026-05': 900, '2026-07': 1200, '2026-09': 600, '2026-11': 1500 };

export function fixture(overrides: Partial<FinanceData> = {}): FinanceData {
  const transactions: AgentTx[] = [];
  let n = 0;
  const add = (t: Omit<AgentTx, 'id' | 'isMine' | 'base' | 'currency'> & { currency?: string }) => {
    const currency = t.currency ?? 'RUB';
    transactions.push({
      ...t, id: `tx-${++n}`, currency, base: currency === 'USD' ? t.native * USD : t.native, isMine: t.person === ME,
    });
  };
  const at = (month: string, day: number) => `${month}-${String(day).padStart(2, '0')}`;

  // A stray entry from a trial years ago: not a history.
  add({ date: '2023-10-05', type: 'expense', native: 500, category: 'Прочее', account: 'Тинькофф', person: ME, note: 'проба' });

  for (let month = '2026-02'; month <= '2026-12'; month = addMonths(month, 1)) {
    for (const [day, category, amount, note = '', person = ME, account = 'Тинькофф'] of [...EVERY_MONTH, ...(SPECIAL[month] ?? [])]) {
      const date = at(month, day);
      // The records begin on 14 February.
      if (date < '2026-02-14' || date > TODAY || day > daysInMonth(month)) continue;
      add({ date, type: 'expense', native: amount, category, account, person, note });
    }
    if (SALARY[month]) add({ date: at(month, 5), type: 'income', native: SALARY[month], category: 'Зарплата', account: 'Тинькофф', person: ME, note: 'ООО Ромашка' });
    if (FREELANCE[month]) {
      add({ date: at(month, 16), type: 'income', native: FREELANCE[month], currency: 'USD', category: 'Фриланс', account: 'Dollar', person: ME, note: 'Upwork' });
    }
  }
  add({ date: at('2026-12', 5), type: 'income', native: 200000, category: 'Зарплата', account: 'Тинькофф', person: ME, note: 'ООО Ромашка' });
  transactions.sort((a, b) => (a.date < b.date ? 1 : a.date > b.date ? -1 : 0));

  const category = (id: string, name: string, type: 'income' | 'expense') => ({ id, name, type });
  return {
    today: TODAY,
    currency: 'RUB',
    lang: 'ru',
    tone: 'balanced',
    accounts: [
      { id: 'a1', name: 'Тинькофф', currency: 'RUB', balance: 214500, balanceBase: 214500, isShared: false },
      { id: 'a2', name: 'Dollar', currency: 'USD', balance: 3150, balanceBase: 3150 * USD, isShared: false },
      { id: 'a3', name: 'Семейный', currency: 'RUB', balance: 38200, balanceBase: 38200, isShared: true },
      { id: 'a4', name: 'Наличные', currency: 'RUB', balance: 7000, balanceBase: 7000, isShared: false },
    ],
    transactions,
    transfers: [
      { date: '2026-12-02', from: 'Dollar', to: 'Тинькофф', native: 500, currency: 'USD', base: 500 * USD },
      { date: '2026-11-20', from: 'Тинькофф', to: 'Наличные', native: 20000, currency: 'RUB', base: 20000 },
      { date: '2026-10-11', from: 'Тинькофф', to: 'Максим', native: 35000, currency: 'RUB', base: 35000 },
    ],
    categories: [
      category('c1', 'Продукты', 'expense'), category('c2', 'Кофе', 'expense'), category('c3', 'Ресторан', 'expense'),
      category('c4', 'Транспорт', 'expense'), category('c5', 'Жильё', 'expense'), category('c6', 'Здоровье', 'expense'),
      category('c7', 'Подписки', 'expense'), category('c8', 'Дети', 'expense'), category('c9', 'Техника', 'expense'),
      category('c10', 'Одежда', 'expense'), category('c11', 'Путешествия', 'expense'), category('c12', 'Прочее', 'expense'),
      category('c13', 'Зарплата', 'income'), category('c14', 'Фриланс', 'income'),
    ],
    people: ['Катя'],
    debts: [
      { person: 'Максим', balance: 35000, balanceBase: 35000, currency: 'RUB', dueDate: '2026-12-25', note: 'на ремонт' },
      { person: 'Олег', balance: -12000, balanceBase: -12000, currency: 'RUB', dueDate: null, note: '' },
    ],
    goals: [
      { id: 'g1', name: 'Подушка', saved: 120000, target: 600000, currency: 'RUB', deadline: '2027-12-11' },
      { id: 'g2', name: 'Отпуск', saved: 80000, target: 150000, currency: 'RUB', deadline: null },
    ],
    subscriptions: [
      { name: 'Netflix', amount: 1200, currency: 'RUB', amountBase: 1200, period: 'monthly', nextDate: '2027-01-09' },
      { name: 'iCloud', amount: 149, currency: 'RUB', amountBase: 149, period: 'monthly', nextDate: '2026-12-20' },
      { name: 'Домен', amount: 1200, currency: 'RUB', amountBase: 1200, period: 'yearly', nextDate: '2027-05-01' },
    ],
    budgets: [
      {
        id: 'b1', name: 'Еда', currency: 'RUB', amount: 30000, limit: 30000, spent: 7350, remaining: 22650, utilization: 25,
        periodStart: monthStart('2026-12'), periodEnd: '2026-12-31', daysLeft: 21, safePerDay: 1078.57,
        categories: ['Продукты', 'Кофе', 'Ресторан'], isMine: true,
      },
      {
        id: 'b2', name: 'Техника', currency: 'RUB', amount: 30000, limit: 30000, spent: 42000, remaining: -12000, utilization: 140,
        periodStart: monthStart('2026-12'), periodEnd: '2026-12-31', daysLeft: 21, safePerDay: 0, categories: ['Техника'], isMine: true,
      },
    ],
    assets: [{ name: 'Машина', kind: 'vehicle', value: 900000, valueBase: 900000, currency: 'RUB' }],
    liabilities: [{ name: 'Автокредит', kind: 'loan', value: 250000, valueBase: 250000, currency: 'RUB' }],
    ...overrides,
  };
}
