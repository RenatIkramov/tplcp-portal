/*
  «Роли» — администрирование, группа «Общие справочники» (V161).

  Роль — набор прав и вид: «Поклажедатель» (ровно одна организация),
  «Склад» (свои склады), «Офис 3PL» (поклажедатели и склады по доступам).
  Перечень прав задаёт код — каждое право где-то проверяется, поэтому
  здесь права только включаются в роли, а не заводятся.

  Правила держит сервер (RoleService); экран лишь не предлагает того,
  чего сервер не примет:
    * стандартную роль не удалить и вид ей не сменить;
    * своей роли вид не меняется, пока у неё есть пользователи;
    * права администратора не меняются — у него все, подходящие его виду
      («Администрирование», V165): права администрирования — только у этого
      вида, права «пользователи своей компании / склада / клиентов /
      менеджеров» — у своих видов;
    * роль с пользователями не удаляется;
    * право «пользователи своей компании / своего склада» (V162) — только
      у роли своего вида: у другой галочка серая, с пометкой, для какого
      вида право, и снимается при смене вида.

  Права проверяются по базе на каждом запросе: правка роли действует
  сразу, экран человека обновится при следующем входе.
*/
(function(){
  'use strict';

  const PORTAL = window.PORTAL;
  if (!PORTAL) return;

  // общие помощники — core.js (аудит A4)
  const {esc, say, messageOf} = window.PORTAL;
  const T_ = (k, p) => (typeof T === 'function' ? T(k, p) : k);

  const PANE = 'roles';
  const KINDS = ['depositor', 'warehouse', 'office', 'admin'];
  const GROUPS = ['documents', 'catalog', 'view', 'users', 'admin'];

  /**
   * @type {{roles: AdminRole[], permissions: PermissionRow[], locales: Array<{code: string, name: string, isDefault: boolean}>,
   *         open: string | null, isNew: boolean, names: Record<string, string>, confirmDelete: boolean}}
   */
  const state = {roles: [], permissions: [], locales: [], open: null, isNew: false, names: {}, confirmDelete: false};

  const panel = () => document.getElementById('admin-sub-' + PANE);
  const byId = id => document.getElementById(id);

  /** @param {any} answer */
  function take(answer){
    state.roles = answer.roles || [];
    state.permissions = answer.permissions || [];
    state.locales = answer.locales || [];
  }

  async function load(){
    try {
      take(await PORTAL.fetchJson('/api/admin/role-directory'));
    } catch (e){
      say(messageOf(e));
    }
    state.open ? drawCard() : drawList();
  }

  /* ================= Список ================= */

  function drawList(){
    const host = panel();
    if (!host) return;
    state.open = null;
    state.isNew = false;
    host.innerHTML = '<div class="panel-head">'
      + '<div class="section-title" style="margin:0;">' + esc(T_('admin.button.roles')) + '</div>'
      + '<div class="actions"><button class="btn primary" type="button" id="rolesCreate">'
      + esc(T_('roles.button.create')) + '</button></div></div>'
      + '<div class="table-card"><table id="rolesTable"><thead><tr>'
      + '<th>' + esc(T_('references.column.role')) + '</th>'
      + '<th>' + esc(T_('roles.label.kind')) + '</th>'
      + '<th class="num">' + esc(T_('roles.column.users')) + '</th>'
      + '<th class="num">' + esc(T_('roles.column.permissions')) + '</th>'
      + '</tr></thead><tbody>'
      + state.roles.map(r => '<tr class="clickable" data-role="' + esc(r.code) + '">'
          + '<td>' + esc(r.name) + ' <span style="color:var(--muted);">· ' + esc(r.code) + '</span></td>'
          + '<td>' + esc(T_('role.kind.' + r.roleKind)) + '</td>'
          + '<td class="num">' + esc(String(r.users)) + '</td>'
          + '<td class="num">' + esc(String((r.permissions || []).length)) + '</td></tr>').join('')
      + '</tbody></table></div>';
    const create = byId('rolesCreate');
    if (create) create.onclick = () => openCard(null);
    host.querySelectorAll('tr[data-role]').forEach(tr => {
      /** @type {HTMLElement} */ (tr).onclick = () => openCard(tr.getAttribute('data-role'));
    });
  }

  /* ================= Карточка ================= */

  /** @param {string | null} code */
  async function openCard(code){
    state.isNew = code === null;
    state.open = code || '';
    state.confirmDelete = false;
    state.names = {};
    if (code){
      try {
        state.names = await PORTAL.fetchJson('/api/admin/role-directory/' + encodeURIComponent(code));
      } catch (e){
        say(messageOf(e));
        return;
      }
    }
    drawCard();
  }

  /** @returns {AdminRole} */
  function current(){
    return state.roles.find(r => r.code === state.open)
      || {roleId: 0, code: '', name: '', baseName: '', roleKind: 'office', isSystem: false, users: 0, permissions: []};
  }

  function drawCard(){
    const host = panel();
    if (!host) return;
    const r = current();
    const isAdminRole = r.code === 'admin';
    const kindLocked = !state.isNew && (r.isSystem || r.users > 0);
    const has = new Set(r.permissions || []);
    const input = (/** @type {string} */ id, /** @type {string} */ label, /** @type {string} */ value,
                   /** @type {boolean} */ disabled) =>
      '<div class="kv"><label for="' + id + '">' + esc(label) + '</label>'
      + '<input type="text" class="kv-input kv-input-editable" id="' + id + '" value="' + esc(value) + '"'
      + (disabled ? ' disabled' : '') + '></div>';

    host.innerHTML = '<button class="back-btn" type="button" id="rolesBack">← ' + esc(T_('admin.button.roles')) + '</button>'
      + '<div class="detail-head"><div><h2>' + esc(state.isNew ? T_('roles.title.new_role') : r.name) + '</h2>'
      + (r.isSystem ? '<div class="meta">' + esc(T_('roles.hint.system')) + '</div>' : '') + '</div></div>'
      + '<div class="detail-head"><div class="kv-grid" style="grid-template-columns:repeat(auto-fit,minmax(220px,1fr));width:100%;">'
      + input('roleCode', T_('roles.label.code'), r.code, !state.isNew)
      + state.locales.map(l => input('roleName_' + l.code, T_('roles.label.name', {locale: l.name}),
          state.names[l.code] || (l.isDefault ? r.baseName : '') || '', false)).join('')
      + '<div class="kv"><label for="roleKind">' + esc(T_('roles.label.kind')) + '</label>'
      + '<select id="roleKind" class="kv-input kv-input-editable"' + (kindLocked ? ' disabled' : '') + '>'
      + KINDS.map(k => '<option value="' + k + '"' + (k === r.roleKind ? ' selected' : '') + '>'
          + esc(T_('role.kind.' + k)) + '</option>').join('')
      + '</select></div></div></div>'
      + '<div class="hint" style="margin:-6px 0 14px;">' + esc(T_('roles.hint.kind'))
      + (kindLocked && !r.isSystem ? ' ' + esc(T_('roles.hint.kind_locked')) : '') + '</div>'
      + (isAdminRole ? '<div class="hint" style="margin:0 0 14px;">' + esc(T_('roles.hint.admin_all')) + '</div>' : '')
      + GROUPS.map(g => '<div class="section-title">' + esc(T_('perm.group.' + g)) + '</div>'
          + '<div class="table-card" style="padding:12px 20px;">'
          + state.permissions.filter(p => p.groupCode === g).map(p =>
              '<label style="display:flex;align-items:center;gap:8px;font-size:13.5px;padding:6px 0;">'
              + '<input type="checkbox" class="role-perm" data-perm="' + esc(p.permCode) + '"'
              + (p.roleKind ? ' data-only-kind="' + esc(p.roleKind) + '"' : '')
              + (has.has(p.permCode) ? ' checked' : '') + (isAdminRole ? ' disabled' : '') + '> '
              + esc(T_(p.textKey))
              + (p.roleKind ? ' <span style="color:var(--muted);">· '
                  + esc(T_('roles.hint.perm_kind', {kind: T_('role.kind.' + p.roleKind)})) + '</span>' : '')
              + '</label>').join('')
          + '</div>').join('')
      + '<div class="actions" style="margin-top:18px;display:flex;gap:8px;">'
      + '<button class="btn primary" type="button" id="roleSave">' + esc(T_('portal.text.save')) + '</button>'
      + '<button class="btn ghost" type="button" id="roleCancel">' + esc(T_('common.button.cancel')) + '</button>'
      + (!state.isNew && !r.isSystem && r.users === 0
          ? '<button class="btn" type="button" id="roleDelete">' + esc(T_('roles.button.delete')) + '</button>' : '')
      + '</div>'
      + (state.isNew ? '' : '<details class="history-details" id="roleHistory" style="margin-top:18px;">'
          + '<summary>' + esc(T_('audit.title.change_history')) + '</summary>'
          + '<div id="roleHistoryBody" style="margin-top:12px;"></div></details>');

    const kindSelect = /** @type {HTMLSelectElement | null} */ (byId('roleKind'));
    if (kindSelect && !isAdminRole){
      syncKind(kindSelect.value);
      kindSelect.onchange = () => syncKind(kindSelect.value);
    }

    const back = () => { state.open = null; drawList(); };
    const backBtn = byId('rolesBack');
    if (backBtn) backBtn.onclick = back;
    const cancel = byId('roleCancel');
    if (cancel) cancel.onclick = back;
    const save = byId('roleSave');
    if (save) save.onclick = () => saveCard(r);
    const del = byId('roleDelete');
    if (del) del.onclick = () => deleteRole(r, /** @type {HTMLButtonElement} */ (del));
    const history = /** @type {HTMLDetailsElement | null} */ (byId('roleHistory'));
    if (history) history.addEventListener('toggle', () => {
      const body = byId('roleHistoryBody');
      if (history.open && body) PORTAL.history.show(body, PORTAL.history.url('role', r.code),
          {stillWanted: () => history.isConnected && history.open});
    });
  }

  /**
   * Права, которые действуют только у роли одного вида: у другого вида
   * галочка серая и снята — сервер такое право не сохранит (V162).
   * @param {string} kind
   */
  function syncKind(kind){
    document.querySelectorAll('#admin-sub-roles input.role-perm[data-only-kind]').forEach(el => {
      const box = /** @type {HTMLInputElement} */ (el);
      const fits = box.getAttribute('data-only-kind') === kind;
      box.disabled = !fits;
      if (!fits) box.checked = false;
    });
  }

  /** @param {AdminRole} r */
  async function saveCard(r){
    const value = (/** @type {string} */ id) => {
      const el = /** @type {HTMLInputElement | null} */ (byId(id));
      return el ? el.value : '';
    };
    /** @type {Record<string, string>} */
    const names = {};
    state.locales.forEach(l => { names[l.code] = value('roleName_' + l.code); });
    const body = {
      code: state.isNew ? value('roleCode').trim() : r.code,
      names: names,
      kind: value('roleKind'),
      permissions: [...document.querySelectorAll('#admin-sub-roles input.role-perm')]
          .filter(x => /** @type {HTMLInputElement} */ (x).checked)
          .map(x => x.getAttribute('data-perm') || '')
    };
    try {
      const answer = state.isNew
        ? await PORTAL.api('POST', '/api/admin/role-directory', body)
        : await PORTAL.api('PUT', '/api/admin/role-directory/' + encodeURIComponent(r.code), body);
      take(answer);
      say(T_('roles.message.saved'));
      state.open = null;
      drawList();
      // роли в карточке пользователя — те же: список пересобирается
      if (typeof window.portalReloadAdminUsers === 'function') window.portalReloadAdminUsers();
    } catch (e){
      say(messageOf(e));
    }
  }

  /**
   * Удаление — со вторым нажатием: кнопка сперва спрашивает «Удалить роль «…»?»
   * (окно браузера блокировало бы страницу).
   * @param {AdminRole} r
   * @param {HTMLButtonElement} btn
   */
  async function deleteRole(r, btn){
    if (!state.confirmDelete){
      state.confirmDelete = true;
      btn.textContent = T_('roles.confirm.delete', {name: r.name});
      return;
    }
    try {
      take(await PORTAL.api('DELETE', '/api/admin/role-directory/' + encodeURIComponent(r.code)));
      say(T_('roles.message.deleted'));
      state.open = null;
      drawList();
    } catch (e){
      say(messageOf(e));
    }
  }

  /* ================= Установка ================= */

  function install(){
    // Читается при каждом открытии вкладки: роли могли поменять в другом окне.
    PORTAL.onAdminSub(sub => {
      if (sub === PANE && PORTAL.can('admin.roles')) load();
    });
  }

  /** Смена языка: подписи собраны кодом — рисуем заново. Зовёт i18n.js по имени. */
  window.renderRoles = function(){
    const host = panel();
    if (!host || !host.classList.contains('active') || !PORTAL.can('admin.roles')) return;
    state.open ? drawCard() : drawList();
  };

  if (document.readyState === 'loading'){
    document.addEventListener('DOMContentLoaded', install);
  } else {
    install();
  }
})();
