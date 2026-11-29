
(function(){
  'use strict';

  const PORTAL = window.PORTAL;
  if (!PORTAL) return;

  // общие помощники — core.js (аудит A4)
  const {say, messageOf} = window.PORTAL;

  /**
   * Скачивание шаблона с откликом на нажатие.
   *
   * <p>Файл приходит целиком, а уже потом браузер показывает загрузку.
   * Пока сервер его собирает, кнопка прежде никак не отзывалась, и
   * человек жал ещё раз — и получал несколько одинаковых файлов. Теперь
   * кнопка сразу говорит «Готовлю шаблон…» и до прихода файла (или
   * сообщения об ошибке) не нажимается: повторные клики пропадают.
   */
  /**
   * @param {BusyButton} btn
   * @param {string} url
   * @param {string} nameKey
   */
  async function downloadTemplate(btn, url, nameKey){
    if (btn && btn.dataset.busy) return;
    const label = btn ? btn.innerHTML : '';
    if (btn){
      btn.dataset.busy = '1';
      btn.disabled = true;
      btn.innerHTML = T('common.button.preparing_template');
    }
    try {
      // нужен cookie сеанса и разбор отказа (403, если загрузка из Excel
      // отключена) — простой переход по ссылке дал бы пустой файл
      const name = await PORTAL.downloadFile(url, T(nameKey) + '.xlsx');
      say(T('common.message.downloading_file', {name: name}));
    } catch (e){
      say(messageOf(e));
    } finally {
      if (btn){
        btn.innerHTML = label;
        btn.disabled = false;
        delete btn.dataset.busy;
      }
    }
  }

  window.portalDownloadSkuTemplate = btn =>
    downloadTemplate(btn, '/api/sku/excel-template', 'common.text.sku_template_file_name');
  window.portalDownloadPackagingTemplate = btn =>
    downloadTemplate(btn, '/api/packaging/excel-template', 'common.text.packaging_template_file_name');
  // Заказ из Excel (V96): тот же отклик на нажатие, что у справочников
  window.portalDownloadOrderTemplate = btn =>
    downloadTemplate(btn, '/api/orders/excel-template', 'orders.text.order_template_file_name');
  // Поступление из Excel (V100)
  window.portalDownloadReceiptTemplate = btn =>
    downloadTemplate(btn, '/api/receipts/excel-template', 'receipts.text.receipt_template_file_name');
  // Перемещение из Excel (V101)
  window.portalDownloadTransferTemplate = btn =>
    downloadTemplate(btn, '/api/transfers/excel-template', 'transfers.text.transfer_template_file_name');

  /**
   * Кнопки «Скачать шаблон Excel» в товарах и упаковках — по своим id,
   * как у документов (doc-import.js).
   *
   * <p>Прежде у кнопок стояла заглушка прототипа «Скачивается:
   * Шаблон_….xlsx», и этот файл находил кнопку по тексту заглушки
   * и подменял обработчик (до V81 кнопка упаковок так и оставалась
   * заглушкой). С 26.11.2026 заглушки в разметке нет.
   *
   * <p>Подключение — сразу при загрузке страницы, а не по входу:
   * подписчики `onLogin` запускаются только после выбора поклажедателя,
   * и администратор с несколькими клиентами до выбора видел бы мёртвые
   * кнопки. Без выбранного клиента сервер сам ответит, что его надо выбрать.
   */
  const TEMPLATE_BUTTONS = {
    skuTemplateBtn: btn => window.portalDownloadSkuTemplate(btn),
    packagingTemplateBtn: btn => window.portalDownloadPackagingTemplate(btn)
  };

  function install(){
    Object.entries(TEMPLATE_BUTTONS).forEach(([id, run]) => {
      const btn = /** @type {BusyButton | null} */ (document.getElementById(id));
      if (btn) btn.onclick = () => run(btn);
    });
  }

  if (document.readyState === 'loading'){
    document.addEventListener('DOMContentLoaded', install);
  } else {
    install();
  }
})();
