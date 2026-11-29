/*
  Личный кабинет (11.11.2026). Прежде — демо прототипа (js/demo/profile.js):
  ниже шапки реквизиты и менеджер с прочерками, адрес склада в коде,
  пустые списки и кнопка-заглушка «Создать пользователя».

  Шапка — из входа (auth.js, PORTAL.uiUser); остальное — GET /api/me/profile
  (ProfileService):
    * поклажедатель — «Организация» (реквизиты выбранного клиента),
      «Ваш менеджер» (менеджеры с доступом к клиенту), «Доступные склады»;
    * остальные роли — «Зона доступа»: поклажедатели и склады, списком
      или «все», как задано в карточке пользователя (V110).
  Вкладка «Пользователи» (V162, V163) — у кого есть право «кем управляю»:
  своей компании (администратор поклажедателя), своего склада (оператор
  склада), своих клиентов (менеджер), менеджеров и всех клиентов
  (начальник отдела продаж). Список тех, кем человек вправе управлять, —
  заблокировать, разблокировать, выдать временный пароль; с правом
  «Заводить пользователей» — ещё «+ Создать пользователя» (GET|POST
  /api/me/team, TeamService). Кого показывать и что предлагать при
  заведении, решает сервер; себя в списке нет. Остальным вкладок нет —
  кабинет как прежде.

  Кабинет рисуют вход (auth.js) и смена языка (i18n.js) — по имени renderProfile.
*/
(function(){
  'use strict';

  const PORTAL = window.PORTAL;
  if (!PORTAL) return;

  // общие помощники — core.js (аудит A4)
  const {esc, dash, say, messageOf} = window.PORTAL;
  const ruDate = iso => {
    if (!iso) return '—';
    const d = String(iso).slice(0, 10).split('-');
    return d.length === 3 ? d[2] + '.' + d[1] + '.' + d[0] : iso;
  };

  /**
   * Ответ сервера для кабинета; null — ещё не пришёл или не дали
   * (например, пока не сменён выданный пароль).
   * @type {any}
   */
  let data = null;
  /** Чей это ответ: сменился вход или клиент — спрашиваем заново. */
  let dataFor = '';

  /**
   * Вкладка «Пользователи» (V162).
   * @type {{tab: 'profile' | 'users', users: any[] | null, error: string, password: {login: string, password: string} | null,
   *         confirm: string, options: any, creating: boolean, created: boolean, newRole: string}}
   * options — что можно выбрать при заведении (GET /api/me/team/options, V163).
   */
  const team = {tab: 'profile', users: null, error: '', password: null, confirm: '',
    options: null, creating: false, created: false, newRole: ''};
  const SCOPES = ['users.company', 'users.warehouse', 'users.clients', 'users.managers'];
  const mayManage = () => SCOPES.some(p => PORTAL.can(p));
  /** Пояснение над списком — по самому широкому кругу человека. */
  const hintKey = () => PORTAL.can('users.managers') ? 'team.hint.managers'
    : PORTAL.can('users.clients') ? 'team.hint.clients'
    : PORTAL.can('users.warehouse') ? 'team.hint.warehouse' : 'team.hint.company';

  const kv = (labelKey, value) => '<div class="kv"><label>' + esc(T(labelKey)) + '</label><div>'
    + esc(dash(value)) + '</div></div>';
  const grid = inner => '<div class="detail-head"><div class="kv-grid"'
    + ' style="grid-template-columns:repeat(auto-fit,minmax(220px,1fr));width:100%;">' + inner + '</div></div>';
  const title = key => '<div class="section-title">' + esc(T(key)) + '</div>';
  const muted = text => '<div class="detail-head"><div style="color:var(--muted);font-size:13.5px;">'
    + esc(text) + '</div></div>';

  function head(user){
    const meta = [user.position, user.organization].filter(v => v && v !== '—').join(' · ');
    return '<div class="detail-head"><div>'
      + '<h2>' + esc(user.fullName || user.login) + '</h2>'
      + (meta ? '<div class="meta">' + esc(meta) + '</div>' : '')
      + '<div class="kv-grid">'
      + kv('common.column.email', user.login)
      + kv('partners.label.phone', user.phone)
      + kv('admin.text.portal_role', data && data.roleName)
      + kv('admin.text.last_sign_in', user.lastLogin)
      + '</div></div>'
      + '<div class="actions"><button class="btn"' + PORTAL.call('portalOpenPasswordChange') + '>'
      + esc(T('admin.text.change_password2')) + '</button></div></div>';
  }

  function organization(){
    const o = data.organization;
    if (!o) return '';
    return title('admin.text.organization')
      + grid(kv('portal.text.company_name', o.orgName)
        + kv('partners.label.bin', o.bin)
        + kv('common.text.legal_address', o.legalAddress)
        + kv('partners.label.phone', o.phone)
        + kv('common.column.email', o.email)
        + kv('portal.text.contract_number', o.contractNumber)
        + '<div class="kv"><label>' + esc(T('portal.label.contract_valid_until')) + '</label><div>'
        + esc(ruDate(o.contractValidUntil)) + '</div></div>');
  }

  function managers(){
    const list = data.managers || [];
    return title('profile.title.your_manager')
      + (list.length
        ? list.map(m => grid(kv('admin.text.full_name', m.fullName)
            + kv('admin.text.position', m.jobTitle)
            + kv('partners.label.phone', m.phone)
            + kv('common.column.email', m.email))).join('')
        : muted(T('profile.text.no_manager')));
  }

  function warehouseList(){
    const list = data.warehouses || [];
    return list.length
      ? grid(list.map(w => '<div class="kv"><label>' + esc(w.name) + '</label><div>'
          + esc(dash(w.address)) + '</div></div>').join(''))
      : muted(T('admin.text.no_warehouses_assigned'));
  }

  /** Менеджер, сотрудник склада, администратор: кому и где он может работать. */
  function zone(){
    const deps = data.allDepositors ? T('admin.text.all_depositors')
      : ((data.depositors || []).map(d => d.orgName).join(', ') || T('admin.text.no_depositors_assigned'));
    return title('profile.title.access_zone')
      + grid('<div class="kv" style="grid-column:1/-1;"><label>' + esc(T('admin.text.accessible_depositors'))
        + '</label><div>' + esc(deps) + '</div></div>'
        + (data.allWarehouses
          ? '<div class="kv"><label>' + esc(T('admin.title.available_warehouses')) + '</label><div>'
            + esc(T('admin.text.all_warehouses')) + '</div></div>'
          : ''))
      + (data.allWarehouses ? '' : title('admin.title.available_warehouses') + warehouseList());
  }

  function tabs(){
    const btn = (/** @type {string} */ id, /** @type {string} */ key) =>
      '<button type="button" class="admin-subtab-btn' + (team.tab === id ? ' active' : '')
      + '" data-profile-tab="' + id + '">' + esc(T(key)) + '</button>';
    return '<div class="admin-subtabs" id="profileTabs">'
      + btn('profile', 'profile.button.profile') + btn('users', 'profile.button.users') + '</div>';
  }

  /**
   * Клиент или склады человека — по виду его роли.
   * @param {any} u
   */
  function accessOf(u){
    if (u.roleKind === 'warehouse') return u.allWarehouses ? T('admin.text.all_warehouses') : dash(u.warehouseNames);
    if (u.roleKind === 'office' && u.allDepositors) return T('admin.text.all_depositors');
    return dash(u.depositorNames);
  }

  /** @param {any} u */
  function teamRow(u){
    const badgeClass = {'01': 'ok', '02': 'warn', '03': 'err'}[u.userStatusCode] || 'warn';
    const hint = u.userStatusCode === '02' ? ' title="' + esc(T('admin.hint.must_change_password_badge')) + '"' : '';
    const confirming = team.confirm === u.userId;
    const block = u.isActive
      ? '<button type="button" class="btn" data-team-block="' + esc(u.userId) + '">'
        + esc(T(confirming ? 'team.confirm.block' : 'team.button.block')) + '</button>'
      : '<button type="button" class="btn" data-team-unblock="' + esc(u.userId) + '">'
        + esc(T('team.button.unblock')) + '</button>';
    return '<tr data-team-user="' + esc(u.userId) + '">'
      + '<td><strong>' + esc(u.fullName) + '</strong>'
      + (u.userPosition ? '<div style="color:var(--muted);font-size:12.5px;">' + esc(u.userPosition) + '</div>' : '')
      + '</td><td>' + esc(u.login) + '</td><td>' + esc(u.roleName) + '</td>'
      + '<td>' + esc(accessOf(u)) + '</td>'
      + '<td><span class="badge ' + badgeClass + '"' + hint + '><span class="dot"></span>'
      + esc(u.userStatusName || '') + '</span></td>'
      + '<td style="white-space:nowrap;">' + block
      + (u.isActive ? ' <button type="button" class="btn ghost" data-team-password="' + esc(u.userId) + '">'
        + esc(T('team.button.password')) + '</button>' : '')
      + '</td></tr>';
  }

  /** Окно «Новый пользователь»: поля — по виду выбранной роли. */
  function createForm(){
    const o = team.options;
    const role = (o.roles || []).find((/** @type {any} */ r) => r.code === team.newRole) || o.roles[0];
    team.newRole = role.code;
    const field = (/** @type {string} */ id, /** @type {string} */ key) =>
      '<div class="kv"><label for="' + id + '">' + esc(T(key)) + '</label>'
      + '<input type="text" class="kv-input kv-input-editable" id="' + id + '"></div>';
    const check = (/** @type {string} */ cls, /** @type {string} */ value, /** @type {string} */ label) =>
      '<label style="display:flex;align-items:center;gap:8px;font-size:13.5px;padding:4px 0;">'
      + '<input type="checkbox" class="' + cls + '" value="' + esc(value) + '"> ' + esc(label) + '</label>';
    let access = '';
    if (role.roleKind === 'depositor'){
      access = '<div class="kv"><label for="teamNewClient">' + esc(T('team.label.client')) + '</label>'
        + '<select id="teamNewClient" class="kv-input kv-input-editable">'
        + (o.depositors || []).map((/** @type {any} */ d) => '<option value="' + esc(d.depositorId) + '">'
            + esc(d.orgName) + '</option>').join('') + '</select></div>';
    } else if (role.roleKind === 'warehouse'){
      access = '<div class="kv" style="grid-column:1/-1;"><label>' + esc(T('team.label.warehouses')) + '</label><div>'
        + (o.warehouses || []).map((/** @type {any} */ w) => check('team-new-wh', w.warehouseId, w.name)).join('')
        + '</div></div>';
    } else {
      access = '<div class="kv" style="grid-column:1/-1;"><label>' + esc(T('team.label.clients')) + '</label><div>'
        + (o.mayGiveAllDepositors ? check('team-new-all', '1', T('admin.label.all_depositors')) : '')
        + (o.depositors || []).map((/** @type {any} */ d) => check('team-new-dep', d.depositorId, d.orgName)).join('')
        + '</div></div>';
    }
    return '<div class="table-card" id="teamCreate" style="padding:16px 20px;margin-bottom:14px;">'
      + '<div class="section-title" style="margin-top:0;">' + esc(T('team.title.new_user')) + '</div>'
      + '<div class="kv-grid" style="grid-template-columns:repeat(auto-fit,minmax(220px,1fr));">'
      + field('teamNewLogin', 'references.column.login')
      + field('teamNewName', 'admin.text.full_name')
      + field('teamNewPosition', 'admin.text.position')
      + field('teamNewPhone', 'partners.label.phone')
      + '<div class="kv"><label for="teamNewRole">' + esc(T('references.column.role')) + '</label>'
      + '<select id="teamNewRole" class="kv-input kv-input-editable">'
      + o.roles.map((/** @type {any} */ r) => '<option value="' + esc(r.code) + '"'
          + (r.code === role.code ? ' selected' : '') + '>' + esc(r.roleName) + '</option>').join('')
      + '</select></div>' + access + '</div>'
      + '<div class="actions" style="margin-top:12px;display:flex;gap:8px;">'
      + '<button type="button" class="btn primary" id="teamNewSave">' + esc(T('admin.text.create_user')) + '</button>'
      + '<button type="button" class="btn ghost" id="teamNewCancel">' + esc(T('common.button.cancel')) + '</button>'
      + '</div></div>';
  }

  function teamPane(){
    let html = muted(T(hintKey()));
    const mayCreate = team.options && (team.options.roles || []).length > 0;
    if (mayCreate && !team.creating){
      html += '<div class="actions" style="margin:0 0 12px;"><button type="button" class="btn primary" id="teamCreateBtn">'
        + esc(T('team.button.create')) + '</button></div>';
    }
    if (mayCreate && team.creating) html += createForm();
    if (team.password){
      html += '<div class="detail-head" id="teamPassword"><div style="font-size:13.5px;">'
        + esc(T(team.created ? 'team.hint.created' : 'team.text.password_issued', team.password)) + '</div></div>';
    }
    if (team.error) return html + muted(team.error);
    if (!team.users) return html;
    if (!team.users.length) return html + muted(T('team.text.none'));
    return html + '<div class="table-card"><table id="teamTable"><thead><tr>'
      + '<th>' + esc(T('references.column.full_name')) + '</th>'
      + '<th>' + esc(T('references.column.login')) + '</th>'
      + '<th>' + esc(T('references.column.role')) + '</th>'
      + '<th>' + esc(T('team.column.access')) + '</th>'
      + '<th>' + esc(T('billing.column.status')) + '</th><th></th>'
      + '</tr></thead><tbody>' + team.users.map(teamRow).join('') + '</tbody></table></div>';
  }

  function draw(user){
    const el = document.getElementById('profileContent');
    if (!el || !user) return;
    const withTeam = mayManage();
    if (!withTeam) team.tab = 'profile';
    let html = head(user) + (withTeam ? tabs() : '');
    if (team.tab === 'users'){
      html += teamPane();
    } else if (data){
      html += user.roleKind === 'depositor'
        ? organization() + managers() + title('admin.title.available_warehouses') + warehouseList()
        : zone();
    }
    el.innerHTML = html;
    wire(el, user);
  }

  /**
   * @param {HTMLElement} el
   * @param {PortalUiUser} user
   */
  function wire(el, user){
    el.querySelectorAll('[data-profile-tab]').forEach(b => {
      /** @type {HTMLElement} */ (b).onclick = () => {
        team.tab = /** @type {'profile' | 'users'} */ (b.getAttribute('data-profile-tab'));
        team.password = null;
        team.confirm = '';
        team.creating = false;
        draw(user);
        if (team.tab === 'users') loadTeam(user);
      };
    });
    el.querySelectorAll('[data-team-block]').forEach(b => {
      /** @type {HTMLElement} */ (b).onclick = () => {
        const id = b.getAttribute('data-team-block') || '';
        // второе нажатие — блокировка (окно браузера блокировало бы страницу)
        if (team.confirm !== id){
          team.confirm = id;
          draw(user);
          return;
        }
        setActive(user, id, false);
      };
    });
    el.querySelectorAll('[data-team-unblock]').forEach(b => {
      /** @type {HTMLElement} */ (b).onclick = () => setActive(user, b.getAttribute('data-team-unblock') || '', true);
    });
    const open = el.querySelector('#teamCreateBtn');
    if (open) /** @type {HTMLElement} */ (open).onclick = () => { team.creating = true; team.password = null; draw(user); };
    const cancel = el.querySelector('#teamNewCancel');
    if (cancel) /** @type {HTMLElement} */ (cancel).onclick = () => { team.creating = false; draw(user); };
    const role = /** @type {HTMLSelectElement | null} */ (el.querySelector('#teamNewRole'));
    if (role) role.onchange = () => {
      // поля доступа зависят от вида роли — набранное в анкете сохраняем
      const keep = ['teamNewLogin', 'teamNewName', 'teamNewPosition', 'teamNewPhone'].map(id => [id, value(id)]);
      team.newRole = role.value;
      draw(user);
      keep.forEach(([id, v]) => { const f = /** @type {HTMLInputElement | null} */ (document.getElementById(id)); if (f) f.value = v; });
    };
    const save = el.querySelector('#teamNewSave');
    if (save) /** @type {HTMLElement} */ (save).onclick = () => createUser(user);
    el.querySelectorAll('[data-team-password]').forEach(b => {
      /** @type {HTMLElement} */ (b).onclick = () => issuePassword(user, b.getAttribute('data-team-password') || '');
    });
  }

  /** @param {string} id */
  const value = id => {
    const el = /** @type {HTMLInputElement | null} */ (document.getElementById(id));
    return el ? el.value : '';
  };

  /** @param {PortalUiUser} user */
  async function createUser(user){
    const role = (team.options.roles || []).find((/** @type {any} */ r) => r.code === team.newRole);
    if (!role) return;
    const checked = (/** @type {string} */ cls) => [...document.querySelectorAll('#teamCreate input.' + cls)]
      .filter(x => /** @type {HTMLInputElement} */ (x).checked).map(x => /** @type {HTMLInputElement} */ (x).value);
    const body = {
      login: value('teamNewLogin').trim(), fullName: value('teamNewName').trim(),
      position: value('teamNewPosition').trim(), phone: value('teamNewPhone').trim(), roleCode: role.code,
      depositorIds: role.roleKind === 'depositor' ? [value('teamNewClient')]
        : role.roleKind === 'office' ? checked('team-new-dep') : [],
      allDepositors: role.roleKind === 'office' && checked('team-new-all').length > 0,
      warehouseIds: role.roleKind === 'warehouse' ? checked('team-new-wh') : []
    };
    try {
      const answer = await PORTAL.api('POST', '/api/me/team', body);
      team.users = answer.users;
      team.password = {login: answer.login, password: answer.password};
      team.created = true;
      team.creating = false;
    } catch (e){
      say(messageOf(e));
      return;
    }
    draw(user);
  }

  /** @param {PortalUiUser} user */
  async function loadTeam(user){
    try {
      const [list, options] = await Promise.all([PORTAL.fetchJson('/api/me/team'),
        PORTAL.fetchJson('/api/me/team/options')]);
      team.users = list;
      team.options = options;
      team.error = '';
    } catch (e){
      team.users = null;
      team.error = messageOf(e);
    }
    draw(user);
  }

  /**
   * @param {PortalUiUser} user
   * @param {string} id
   * @param {boolean} active
   */
  async function setActive(user, id, active){
    const who = (team.users || []).find(u => u.userId === id);
    team.confirm = '';
    try {
      team.users = await PORTAL.api('PUT', '/api/me/team/' + encodeURIComponent(id) + '/active', {isActive: active});
      team.password = null;
      team.created = false;
      say(T(active ? 'team.message.unblocked' : 'team.message.blocked', {name: who ? who.fullName : ''}));
    } catch (e){
      say(messageOf(e));
    }
    draw(user);
  }

  /**
   * @param {PortalUiUser} user
   * @param {string} id
   */
  async function issuePassword(user, id){
    team.confirm = '';
    try {
      const answer = await PORTAL.api('POST', '/api/me/team/' + encodeURIComponent(id) + '/password');
      team.users = answer.users;
      team.password = {login: answer.login, password: answer.password};
      team.created = false;
    } catch (e){
      say(messageOf(e));
    }
    draw(user);
  }

  async function load(user){
    const key = user.login + '|' + ((PORTAL.session && PORTAL.session.depositorId) || '');
    if (key === dataFor && data) return;
    try {
      data = await PORTAL.fetchJson('/api/me/profile');
      dataFor = key;
    } catch (e){
      // Например, пока не сменён выданный пароль: шапку видно и без этого.
      data = null;
      dataFor = '';
    }
  }

  /** Открыть кабинет: читаем при каждом открытии — клиента могли сменить. */
  window.openProfile = function(){
    team.tab = 'profile';
    team.password = null;
    window.showView('profile');
    window.renderProfile(PORTAL.uiUser);
  };

  /**
   * Нарисовать кабинет: шапку сразу, остальное — когда ответит сервер.
   * @param {PortalUiUser | null | undefined} user
   */
  window.renderProfile = function(user){
    if (!user) return;
    draw(user);
    load(user).then(() => draw(user)).catch(() => {});
  };

  // Сменили клиента — реквизиты и менеджеры другие: при следующем
  // открытии кабинета спросим заново.
  PORTAL.onLogin(() => {
    dataFor = '';
    team.tab = 'profile';
    team.users = null;
    team.password = null;
  });
})();
