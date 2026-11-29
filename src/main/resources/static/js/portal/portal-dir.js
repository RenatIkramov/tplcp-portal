
(function(){
  'use strict';

  const PORTAL = window.PORTAL;
  if (!PORTAL) return;

  /** «Общие справочники и настройки клиентов» — право роли (V161). */
  const isAdmin = () => PORTAL.can('admin.directories');
  const mayEdit = isAdmin;

  // общие помощники — core.js (аудит A4)
  const {dash, esc, say} = window.PORTAL;
  const ruDate = iso => {
    if (!iso) return '—';
    const d = String(iso).slice(0, 10).split('-');
    return d.length === 3 ? d[2] + '.' + d[1] + '.' + d[0] : iso;
  };

  async function api(method, url, body){
    const opt = {method: method, headers: {'Accept': 'application/json'}};
    if (body !== undefined){
      opt.headers['Content-Type'] = 'application/json';
      opt.body = JSON.stringify(body);
    }
    const resp = await fetch(url, opt);
    if (!resp.ok) throw new Error(await PORTAL.responseMessage(resp));
    return resp.status === 204 ? null : resp.json();
  }

  /* ================= Два справочника с карточкой ================= */

  /** Вид объекта в журнале действий для «Истории» карточки (V118). */
  const HISTORY_TYPES = {warehousesDir: 'warehouse', depositorsDir: 'depositor', operatorsDir: 'operator'};

  const DIRS = {
    warehousesDir: {
      titleKey: 'sku.label.warehouse', newTitleKey: 'portal.text.new_warehouse',
      list: '/api/admin/warehouse-directory', base: '/api/admin/warehouses',
      key: 'warehouseId', body: 'warehousesDirBody', count: 'warehousesDirCount',
      // идентификатор склада = его код в WMS, задаётся один раз при создании
      idField: {col: 'warehouse_id', readCol: 'warehouseId', labelKey: 'portal.label.wms_identifier'},
      fields: [
        {col: 'code', labelKey: 'references.column.code', required: true},
        {col: 'name', labelKey: 'portal.label.warehouse_name', required: true},
        {col: 'address', labelKey: 'portal.label.address'},
        {col: 'area_m2', readCol: 'areaM2',
         labelKey: 'portal.label.warehouse_area', num: true},
        {col: 'work_hours', readCol: 'workHours', labelKey: 'portal.label.work_hours'},
        {col: 'responsible', labelKey: 'portal.label.responsible_person'},
        {col: 'phone', labelKey: 'partners.label.phone'},
        {col: 'email', labelKey: 'common.column.email'}
      ],
      columns: ['code', 'name', 'address', 'responsible', 'phone', 'email']
    },
    depositorsDir: {
      titleKey: 'admin.column.depositor', newTitleKey: 'portal.text.new_depositor',
      list: '/api/admin/depositor-directory', base: '/api/admin/depositor-directory',
      key: 'depositorId', body: 'depositorsDirBody', count: 'depositorsDirCount',
      // поклажедателя портал принимает анкетой целиком, а не набором колонок
      asRecord: true,
      fields: [
        {col: 'code', labelKey: 'references.column.code', required: true},
        {col: 'orgName', labelKey: 'portal.text.company_name', required: true},
        {col: 'bin', labelKey: 'portal.text.company_bin'},
        {col: 'legalAddress', labelKey: 'portal.text.legal_address'},
        {col: 'phone', labelKey: 'partners.label.phone'},
        {col: 'email', labelKey: 'common.column.email'},
        {col: 'contractNumber', labelKey: 'portal.text.contract_number'},
        {col: 'contractValidUntil', labelKey: 'portal.label.contract_valid_until', date: true}
      ],
      columns: ['code', 'orgName', 'bin', 'legalAddress', 'phone', 'email',
                'contractNumber', 'contractValidUntil']
    },
    operatorsDir: {
      titleKey: 'admin.title.operator_organization', newTitleKey: 'admin.title.new_organization',
      list: '/api/admin/operator-directory', base: '/api/admin/operator-directory',
      key: 'operatorId', body: 'operatorsDirBody', count: 'operatorsDirCount',
      asRecord: true,
      fields: [
        {col: 'code', labelKey: 'admin.column.organization_code', required: true},
        {col: 'name', labelKey: 'portal.text.company_name', required: true},
        {col: 'bin', labelKey: 'portal.text.company_bin'},
        {col: 'legalAddress', labelKey: 'portal.text.legal_address'},
        {col: 'bankName', labelKey: 'admin.column.bank'},
        {col: 'bankAccount', labelKey: 'admin.column.bank_account'},
        {col: 'phone', labelKey: 'partners.label.phone'},
        {col: 'email', labelKey: 'common.column.email'},
        // страницы портала — абзацы текста, им нужна не строка ввода
        {col: 'aboutContent', labelKey: 'admin.label.about_page', long: true},
        {col: 'contactsContent', labelKey: 'admin.label.contacts_page', long: true}
      ],
      columns: ['code', 'name', 'bin', 'bankName', 'bankAccount', 'phone', 'email']
    }
  };

  /**
   * tab — вкладка карточки поклажедателя: «Реквизиты» (requisites) или
   * настройки клиента из dep-visibility.js (sections, fields, labels).
   * @type {{dir: string | null, mode: string, id: string | null, row: CardRow | null, draft: CardRow,
   *         tab: string}}
   */
  const state = {dir: null, mode: 'view', id: null, row: null, draft: {}, tab: 'requisites'};

  /**
   * Свой склад списков, а НЕ общий PORTAL.catalog.
   *
   * <p>Отсюда росла поломка, которую видно было только у админа:
   * выбрал поклажедателя — справочник «Поклажедатели» пуст, обновил
   * страницу — на месте. PORTAL.catalog — это данные ВЫБРАННОГО
   * клиента, и смена клиента их законно забывает (PORTAL.forgetAll
   * чистит хранилище целиком, ключ за ключом). Склады, поклажедатели
   * и организации оператора лежали там же — и забывались вместе
   * с чужими товарами. Перечитать их было некому: грузятся они
   * на onSession («кто вошёл»), а смена клиента прогоняет только
   * onLogin («чьи данные»).
   *
   * <p>Поэтому список портала живёт отдельно — как уже живут единицы
   * измерения, пользователи, доступы и типы документов: у каждого
   * свой состав. Исключение в forgetAll решило бы сегодняшний случай
   * и промолчало бы о следующем справочнике портала, который кто-то
   * положит в общее хранилище.
   */
  /** @type {{rows: Record<string, CardRow[]>, error: Record<string, string | null>}} */
  const lists = {rows: {}, error: {}};
  PORTAL.portalDirLists = lists;

  function ensureView(){
    if (document.getElementById('view-portaldir-detail')) return;
    const anchor = document.getElementById('view-sku-detail');
    if (!anchor) return;
    const section = document.createElement('section');
    section.className = 'view';
    section.id = 'view-portaldir-detail';
    section.innerHTML =
        '<div class="panel-head">'
      + '<button class="back-btn"' + PORTAL.call('portalDirBack') + '>' + T('portal.text.back_to_list') + '</button>'
      + '<div class="actions" id="portalDirActions"></div></div>'
      + '<div class="detail-head"><h2 id="portalDirTitle" style="margin:0 0 16px;"></h2></div>'
      + '<div class="admin-subtabs" id="portalDirTabs" style="display:none;"></div>'
      + '<div id="portalDirBody" style="margin-top:16px;"></div>';
    anchor.parentNode.insertBefore(section, anchor.nextSibling);
  }

  function value(field){
    if (Object.prototype.hasOwnProperty.call(state.draft, field.col)) return state.draft[field.col];
    // Отправляем поле под именем колонки базы, а приходит оно в camelCase:
    // readCol говорит, где его искать в ответе.
    return (state.row || {})[field.readCol || field.col];
  }

  window.portalDirField = function(el){
    state.draft[el.getAttribute('data-col')] = el.value === '' ? null : el.value;
  };

  function fieldHtml(field, readOnly){
    const v = value(field);
    if (readOnly){
      if (field.long){
        return '<div class="kv" style="grid-column:1/-1;"><label>' + PORTAL.t(field.labelKey)
          + '</label><div style="white-space:pre-wrap;">' + esc(dash(v)) + '</div></div>';
      }
      return '<div class="kv"><label>' + PORTAL.t(field.labelKey) + '</label><div>'
        + esc(field.date ? ruDate(v) : dash(v)) + '</div></div>';
    }
    // Содержимое страниц «О нас» и «Контакты» — это абзацы текста,
    // в одну строку ввода они не помещаются.
    if (field.long){
      return '<div class="kv" style="grid-column:1/-1;"><label>' + PORTAL.t(field.labelKey)
        + '</label><div><textarea class="kv-input kv-input-editable" rows="6"'
        + ' style="width:100%; resize:vertical; font-family:inherit;"'
        + ' data-col="' + field.col + '"' + PORTAL.callOnInput('portalDirField', PORTAL.SELF) + '>'
        + esc(v === null || v === undefined ? '' : v) + '</textarea></div></div>';
    }
    return '<div class="kv"><label>' + PORTAL.t(field.labelKey) + (field.required ? ' *' : '')
      + '</label><div style="min-width:320px;"><input class="kv-input kv-input-editable" type="'
      + (field.date ? 'date' : 'text') + '" value="'
      + esc(v === null || v === undefined ? '' : (field.date ? String(v).slice(0, 10) : v))
      + '" data-col="' + field.col + '"' + PORTAL.callOnInput('portalDirField', PORTAL.SELF) + '/></div></div>';
  }

  function render(){
    ensureView();
    const dir = DIRS[state.dir];
    const editing = state.mode !== 'view';
    const archived = state.row && state.row.isActive === false;
    document.getElementById('portalDirTitle').innerHTML =
        esc(state.mode === 'create' ? T(dir.newTitleKey)
            : (state.row && (state.row.name || state.row.orgName)) || T(dir.titleKey))
      + (archived ? ' <span class="count">' + T('partners.text.archived') + '</span>' : '');

    let actions = '';
    if (editing){
      actions = '<button class="btn primary"' + PORTAL.call('portalDirSave') + '>' + T('portal.text.save') + '</button>'
        + '<button class="btn ghost"' + PORTAL.call('portalDirCancel') + '>' + T('common.button.cancel') + '</button>';
    } else if (mayEdit() && state.id){
      actions = '<button class="btn primary"' + PORTAL.call('portalDirEdit') + '>' + T('sku.text.edit') + '</button>'
        + '<button class="btn"' + PORTAL.call('portalDirArchive', archived) + '>'
        + (archived ? T('sku.text.restore_from_archive') : T('portal.text.archive')) + '</button>'
        + '<button class="btn ghost"' + PORTAL.call('portalDirDelete') + '>' + T('common.button.delete') + '</button>';
    }
    document.getElementById('portalDirActions').innerHTML = actions;

    // Карточка поклажедателя — с вкладками настроек клиента. У нового
    // (ещё не сохранён) настраивать некого; на время правки реквизитов
    // вкладки прячутся — иначе неясно, что сохраняет какая кнопка.
    const ds = PORTAL.depositorSettings;
    const settings = state.dir === 'depositorsDir' && state.id && !editing && ds ? ds : null;
    // «История» (журнал действий, V118) — у сохранённой записи и только
    // администратору: журнал справочников портала читает он один.
    const auditType = HISTORY_TYPES[state.dir];
    const history = !!(auditType && state.id && !editing && PORTAL.can('admin.directories'));
    // «Отчёты» — какие отчёты каталога выданы клиенту (report-catalog.js, V135)
    const reports = settings && PORTAL.depositorReports ? PORTAL.depositorReports : null;
    const tabs = [{id: 'requisites', key: 'portal.tab.requisites'}]
        .concat(settings ? settings.TABS : [])
        .concat(reports ? [reports.TAB] : [])
        .concat(history ? [{id: 'history', key: 'audit.tab.history'}] : []);
    if (!tabs.some(t => t.id === state.tab)) state.tab = 'requisites';
    const tabsEl = /** @type {HTMLElement} */ (document.getElementById('portalDirTabs'));
    tabsEl.style.display = tabs.length > 1 ? '' : 'none';
    tabsEl.innerHTML = tabs.length > 1
      ? tabs.map(t => '<button class="admin-subtab-btn' + (t.id === state.tab ? ' active' : '') + '"'
            + ' type="button" data-tab="' + t.id + '"' + PORTAL.call('portalDirTab', t.id) + '>'
            + esc(T(t.key)) + '</button>').join('')
      : '';
    const bodyEl = /** @type {HTMLElement} */ (document.getElementById('portalDirBody'));
    if (state.tab === 'history' && auditType && state.id){
      const id = state.id;
      const dirKey = state.dir;
      showView('portaldir-detail');
      PORTAL.history.show(bodyEl, PORTAL.history.url(auditType, id),
          {stillWanted: () => state.id === id && state.dir === dirKey && state.tab === 'history'});
      return;
    }
    if (reports && state.tab === reports.TAB.id){
      bodyEl.innerHTML = '';
      showView('portaldir-detail');
      reports.show(state.id || '', bodyEl);
      return;
    }
    if (settings && state.tab !== 'requisites'){
      bodyEl.innerHTML = '';
      showView('portaldir-detail');
      settings.show(state.id || '', state.tab, bodyEl);
      return;
    }

    const fields = [];
    if (dir.idField){
      // идентификатор задаётся только при создании: по нему приходят
      // документы обмена, и менять его задним числом нельзя
      fields.push(Object.assign({}, dir.idField, {required: true}));
    }
    dir.fields.forEach(f => fields.push(f));

    let html = '<div class="kv-grid">' + fields.map(f =>
        fieldHtml(f, !editing || (dir.idField && f.col === dir.idField.col && state.mode !== 'create'))
      ).join('') + '</div>';
    if (state.row && state.row.userCount !== undefined && !editing){
      html += '<div style="color:var(--muted); font-size:13px; margin-top:12px;">'
        + T('admin.text.users_with_access', {count: state.row.userCount}) + '</div>';
    }
    if (editing){
      html += '<div style="color:var(--muted); font-size:12px; margin-top:12px;">'
        + T('common.hint.required_fields_marked') + '</div>';
    }
    bodyEl.innerHTML = html;
    showView('portaldir-detail');
  }

  /** Вкладка карточки поклажедателя. */
  window.portalDirTab = function(tab){
    if (state.tab === 'reports' && PORTAL.depositorReports){
      PORTAL.depositorReports.leave();
    } else if (state.tab !== 'requisites' && state.tab !== 'history' && PORTAL.depositorSettings){
      PORTAL.depositorSettings.leave();
    }
    state.tab = tab;
    render();
  };

  window.portalDirBack = function(){
    // Организации оператора лежат в администрировании, остальные
    // справочники — в разделе «Справочники». Возврат должен попадать
    // туда, откуда человек пришёл.
    if (state.dir === 'operatorsDir'){
      showTab('admin');
      if (typeof showAdminSub === 'function') showAdminSub('operator');
      return;
    }
    // Склады и поклажедатели — тоже в «Общих справочниках» администрирования
    if (state.dir === 'warehousesDir' || state.dir === 'depositorsDir'){
      showTab('admin');
      showAdminSub(state.dir);
      return;
    }
    showTab('references');
    showReferencesSub(state.dir);
  };

  window.portalOpenPortalDir = async function(dirName, id){
    try {
      state.dir = dirName;
      state.mode = 'view';
      state.draft = {};
      state.tab = 'requisites';
      if (PORTAL.depositorSettings) PORTAL.depositorSettings.forget();
      if (PORTAL.depositorReports) PORTAL.depositorReports.forget();
      state.row = await api('GET', DIRS[dirName].base + '/' + encodeURIComponent(id));
      state.id = id;
      render();
    } catch (e){
      say(T('common.message.card_open_failed', {error: e.message}));
    }
  };

  window.portalDirCreate = function(dirName){
    state.dir = dirName;
    state.mode = 'create';
    state.id = null;
    state.row = {};
    state.draft = {};
    render();
  };

  window.portalDirEdit = function(){
    if (state.tab === 'reports' && PORTAL.depositorReports) PORTAL.depositorReports.leave();
    else if (state.tab !== 'requisites' && PORTAL.depositorSettings) PORTAL.depositorSettings.leave();
    state.tab = 'requisites';
    state.mode = 'edit';
    state.draft = {};
    render();
  };

  window.portalDirCancel = function(){
    state.draft = {};
    if (state.mode === 'create'){
      state.mode = 'view';
      portalDirBack();
      return;
    }
    state.mode = 'view';
    render();
  };

  /**
   * Анкета уходит целиком: сервер принимает запись, а не набор полей.
   *
   * Поля берём у открытого справочника, а не у поклажедателя: раньше
   * список был прибит к DIRS.depositorsDir, и у организации оператора
   * уезжали чужие поля — страницы «О нас» и «Контакты» не сохранялись,
   * потому что их в том списке просто нет.
   */
  function recordBody(){
    const out = {};
    (DIRS[state.dir].fields || []).forEach(f => {
      const v = Object.prototype.hasOwnProperty.call(state.draft, f.col)
        ? state.draft[f.col] : (state.row || {})[f.readCol || f.col];
      out[f.col] = v === undefined ? null : v;
    });
    return out;
  }

  window.portalDirSave = async function(){
    const dir = DIRS[state.dir];
    const creating = state.mode === 'create';
    if (!creating && Object.keys(state.draft).length === 0){
      state.mode = 'view';
      render();
      return;
    }
    try {
      const body = dir.asRecord ? recordBody() : state.draft;
      const card = creating
        ? await api('POST', dir.base, body)
        : await api('PUT', dir.base + '/' + encodeURIComponent(state.id || ''), body);
      state.mode = 'view';
      state.row = card;
      state.id = card[dir.key];
      state.draft = {};
      await reload(state.dir);
      render();
      say(creating ? T('portal.text.record_created') : T('sku.text.changes_saved'));
    } catch (e){
      say(e.message);
    }
  };

  window.portalDirArchive = async function(archived){
    try {
      state.row = await api('POST', DIRS[state.dir].base + '/'
          + encodeURIComponent(state.id || '') + '/archive', {active: archived});
      await reload(state.dir);
      render();
      say(archived ? T('portal.text.restored') : T('portal.text.archived3'));
    } catch (e){
      say(e.message);
    }
  };

  window.portalDirDelete = async function(){
    const name = (state.row && (state.row.name || state.row.orgName)) || '';
    if (!window.confirm(T('common.message.confirm_delete_forever', { name: name })
        + '\n' + T('portal.text.if_the_record_is_used_anywhere_the'))) return;
    try {
      await api('DELETE', DIRS[state.dir].base + '/' + encodeURIComponent(state.id || ''));
      await reload(state.dir);
      say(T('portal.message.record_deleted'));
      portalDirBack();
    } catch (e){
      say(e.message);
    }
  };

  /* ---------------- Списки ---------------- */

  async function reload(dirName){
    const dir = DIRS[dirName];
    try {
      lists.rows[dirName] = await api('GET', dir.list);
      lists.error[dirName] = null;
    } catch (e){
      lists.rows[dirName] = lists.rows[dirName] || [];
      lists.error[dirName] = e.message;
    }
    renderDir(dirName);
  }

  function renderDir(dirName){
    const dir = DIRS[dirName];
    const body = document.getElementById(dir.body);
    if (!body) return;
    const show = document.getElementById(dirName + 'ShowArchived')?.checked;
    let rows = (lists.rows[dirName] || []).filter(r => show || r.isActive !== false);
    rows = PORTAL.tables.dirSorted(dirName, rows);
    const counter = document.getElementById(dir.count);
    if (counter) counter.textContent = '(' + rows.length + ')';

    body.innerHTML = rows.length
      ? rows.map(r => '<tr style="cursor:pointer;"' + PORTAL.call('portalOpenPortalDir', dirName, r[dir.key]) + '>'
          + dir.columns.map((c, i) => {
              const v = c === 'contractValidUntil' ? ruDate(r[c]) : dash(r[c]);
              const mark = (i === 0 && r.isActive === false)
                ? ' <span class="count">' + T('portal.text.archived2') + '</span>' : '';
              return '<td>' + (i === 0 ? '<strong>' + esc(v) + '</strong>' : esc(v)) + mark + '</td>';
            }).join('')
          + '</tr>').join('')
      : '<tr><td colspan="' + dir.columns.length + '" style="color:var(--muted);">'
        + (lists.error[dirName] ? T('partners.text.data_unavailable') : T('partners.text.directory_is_empty')) + '</td></tr>';
  }

  window.portalDirArchiveFilter = renderDir;

  // Принимает КЛЮЧ текста кнопки, а не готовую подпись: подпись,
  // подставленная один раз, осталась бы на языке момента отрисовки.
  function decorateList(dirName, labelKey){
    const head = document.querySelector('#admin-sub-' + dirName + ' .panel-head');
    if (!head || document.getElementById(dirName + 'CreateBtn')) return;
    let actions = head.querySelector('.actions');
    if (!actions){
      actions = document.createElement('div');
      actions.className = 'actions';
      head.appendChild(actions);
    }
    actions.insertAdjacentHTML('afterbegin',
        '<label style="font-size:13px; color:var(--muted); margin-right:12px;">'
      + '<input type="checkbox" id="' + dirName + 'ShowArchived"'
      + PORTAL.callOnChange('portalDirArchiveFilter', dirName) + '/> '
      + PORTAL.t('portal.text.show_archived') + '</label>'
      + '<button class="btn primary" id="' + dirName + 'CreateBtn"'
      + ' data-i18n="' + labelKey + '"'
      + PORTAL.call('portalDirCreate', dirName) + '>' + esc(T(labelKey)) + '</button>');
  }

  /* ========= Организации оператора в администрировании =========
     В разметке демо такой подвкладки нет: таблица operator создавалась
     под решение Р2, а экрана у неё не было. Поэтому панель добавляем
     сами. Кнопку — не добавляем: ряд вкладок собирает admin-tabs.js
     по своему списку, иначе место вкладки зависело бы от порядка
     загрузки файлов. Мы лишь сообщаем, что панель готова и чем её
     наполнять.
  ============================================================= */

  function ensureOperatorSub(){
    if (document.getElementById('admin-sub-operator')) return;

    const pane = document.createElement('div');
    pane.className = 'admin-sub';
    pane.id = 'admin-sub-operator';
    pane.innerHTML =
        '<div class="panel-head" style="margin-top:0;">'
      + '<div class="section-title" style="margin:0;" data-i18n="admin.title.operator_organizations">'
      + '' + T('admin.title.operator_organizations') + '</div>'
      + '<div class="actions" id="operatorsDirActions"></div></div>'
      + '<div class="hint" data-i18n="admin.hint.operator_directory"'
      + ' style="margin:-4px 0 12px;">'
      + T('admin.hint.operator_directory') + '</div>'
      + '<div class="table-card"><table><thead><tr>'
      + '<th data-i18n="admin.column.organization_code">' + T('admin.column.organization_code') + '</th>'
      + '<th data-i18n="admin.column.organization_name">' + T('portal.text.company_name') + '</th>'
      + '<th data-i18n="references.column.company_bin">' + T('portal.text.company_bin') + '</th>'
      + '<th data-i18n="admin.column.bank">' + T('admin.column.bank') + '</th>'
      + '<th data-i18n="admin.column.bank_account">' + T('admin.column.bank_account') + '</th>'
      + '<th data-i18n="portal.text.phone">' + T('partners.label.phone') + '</th>'
      + '<th data-i18n="common.column.email">' + T('common.column.email') + '</th>'
      + '</tr></thead><tbody id="operatorsDirBody"></tbody></table></div>'
      + '<div class="count" id="operatorsDirCount" style="margin-top:8px;"></div>';
    const host = document.getElementById('view-admin');
    if (host) host.appendChild(pane);

    if (mayEdit() && !document.getElementById('operatorsDirCreateBtn')){
      const create = document.createElement('button');
      create.className = 'btn primary';
      create.id = 'operatorsDirCreateBtn';
      create.type = 'button';
      create.setAttribute('data-i18n', 'admin.button.create_organization');
      create.textContent = T('admin.button.create_organization');
      create.onclick = () => portalDirCreate('operatorsDir');
      document.getElementById('operatorsDirActions').appendChild(create);
    }
  }

  /* ================= Установка ================= */

  function install(){
    window.renderWarehousesDir = () => renderDir('warehousesDir');
    window.renderDepositorsDir = () => renderDir('depositorsDir');
    PORTAL.tables.dirRegister('warehousesDir', () => renderDir('warehousesDir'));
    PORTAL.tables.dirRegister('depositorsDir', () => renderDir('depositorsDir'));
    // организации оператора — тоже: подписи строк на языке человека
    PORTAL.tables.dirRegister('operatorsDir', () => renderDir('operatorsDir'));

    // onSession, а не onLogin: склады, поклажедатели и организации
    // оператора — справочники ВСЕГО портала,
    // к выбранному клиенту отношения не имеют. На onLogin они не
    // грузились до выбора поклажедателя, и администратор, которому
    // выбор обязателен, видел пустые справочники.
    PORTAL.onSession(() => {
      // Раздел — по праву «Общие справочники» (V161); остальным
      // эти экраны и так не показываются (showReferencesSub).
      if (!isAdmin()) return;
      ensureView();
      if (mayEdit()){
        decorateList('warehousesDir', 'portal.button.create_warehouse');
        decorateList('depositorsDir', 'portal.button.create_depositor');
      }
      ensureOperatorSub();

      // Чем наполнить вкладку, когда её открыли. Список загружается
      // при входе (выше), а перерисовка нужна при каждом открытии:
      // сортировка, галочка «показать архивные» и переименование
      // полей живут на экране, а не в ответе сервера.
      if (PORTAL.adminTabs){
        PORTAL.adminTabs.onOpen('operator', () => renderDir('operatorsDir'));
        PORTAL.adminTabs.onOpen('warehousesDir', () => renderDir('warehousesDir'));
        PORTAL.adminTabs.onOpen('depositorsDir', () => renderDir('depositorsDir'));
      }

      reload('warehousesDir').catch(() => {});
      reload('depositorsDir').catch(() => {});
      reload('operatorsDir').catch(() => {});
    });
  }

  if (document.readyState === 'loading'){
    document.addEventListener('DOMContentLoaded', install);
  } else {
    install();
  }
})();
