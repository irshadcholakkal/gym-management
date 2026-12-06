(() => {
  // Disable active content and remote resources before putting HTML into an isolated frame.
  const sanitizeDocument = html => {
    const doc = new DOMParser().parseFromString(html, 'text/html');
    doc.querySelectorAll('script,base,meta,iframe,object,embed,link,form,input,button,textarea,select,svg,math,audio,video,source').forEach(node => node.remove());
    for (const node of doc.querySelectorAll('*')) {
      for (const attribute of [...node.attributes]) {
        const name = attribute.name.toLowerCase();
        if (name.startsWith('on') || ['href','srcdoc','action','formaction','target','ping','background','srcset','poster'].includes(name) ||
            (name === 'src' && !(node.tagName === 'IMG' && /^data:image\/(png|jpeg|gif|webp);base64,/i.test(attribute.value)))) node.removeAttribute(attribute.name);
      }
    }
    const policy = document.createElement('meta');
    policy.httpEquiv = 'Content-Security-Policy';
    policy.content = "default-src 'none'; script-src 'none'; style-src 'unsafe-inline'; img-src data:; font-src 'none'; base-uri 'none'; form-action 'none'";
    doc.head.prepend(policy);
    return '<!doctype html>' + doc.documentElement.outerHTML;
  };

  window.gymproReceiptPreview = (html, title) => {
    document.getElementById('gympro-receipt-preview')?.remove();
    const srcdoc = sanitizeDocument(html);
    const overlay = document.createElement('section');
    overlay.id = 'gympro-receipt-preview';
    overlay.setAttribute('role','dialog'); overlay.setAttribute('aria-label',title); overlay.setAttribute('aria-modal','true');
    overlay.style.cssText='position:fixed;inset:0;z-index:2147483647;background:#f3f5f8;display:flex;flex-direction:column;font:14px Arial;color:#08152f';
    const toolbar=document.createElement('div');toolbar.style.cssText='display:flex;align-items:center;flex-wrap:wrap;gap:8px;padding:12px;background:white;border-bottom:1px solid #e5e8ee';
    const heading=document.createElement('strong');heading.textContent=title;heading.style.cssText='flex:1;min-width:120px';toolbar.append(heading);
    const frame=document.createElement('iframe');frame.title=title;frame.setAttribute('sandbox','allow-same-origin allow-modals');frame.style.cssText='flex:1;width:100%;border:0;background:white;min-height:0';
    frame.srcdoc=srcdoc;
    const previousFocus=document.activeElement;
    function button(label,action){const b=document.createElement('button');b.textContent=label;b.style.cssText='padding:10px 14px;min-height:44px;border:1px solid #dce3ed;border-radius:10px;background:#ebf2ff;color:#1c5ebf;cursor:pointer';b.onclick=action;toolbar.append(b);return b;}
    const print=button('Print / Save PDF',()=>{frame.contentWindow.focus();frame.contentWindow.print();});
    button('Download HTML',()=>{const url=URL.createObjectURL(new Blob([frame.srcdoc],{type:'text/html'}));const link=document.createElement('a');link.href=url;link.download=(title.toLowerCase().replace(/[^a-z0-9]+/g,'-').replace(/^-|-$/g,'' )||'gympro-document')+'.html';link.click();setTimeout(()=>URL.revokeObjectURL(url),1000);});
    const close=()=>{overlay.remove();previousFocus?.focus();};
    button('Close',close);
    overlay.addEventListener('keydown',event=>{if(event.key==='Escape')close();});
    overlay.append(toolbar,frame);document.body.append(overlay);print.focus();
  };

  // Renders the document to an A4 PDF off-screen, with no visible overlay.
  window.gymproRenderPdf = async (html, title) => {
    if (typeof window.html2pdf !== 'function') throw new Error('PDF renderer unavailable');
    const frame = document.createElement('iframe');
    frame.title = title;
    frame.setAttribute('aria-hidden', 'true');
    frame.setAttribute('sandbox', 'allow-same-origin');
    // A stable A4 width keeps the layout identical on phones and desktops.
    frame.style.cssText = 'position:fixed;left:-10000px;top:0;width:794px;height:1123px;border:0;pointer-events:none';
    try {
      await new Promise((resolve, reject) => {
        const timeout = setTimeout(() => reject(new Error('Document load timed out')), 15000);
        frame.addEventListener('load', () => { clearTimeout(timeout); resolve(); }, { once: true });
        frame.srcdoc = sanitizeDocument(html);
        document.body.append(frame);
      });
      const doc = frame.contentDocument;
      await doc.fonts.ready;
      const buffer = await window.html2pdf().set({
        margin: 10,
        image: { type: 'jpeg', quality: 0.98 },
        html2canvas: {
          scale: 2, backgroundColor: '#ffffff', logging: false,
          // html2pdf moves the body into its own document. Carry the saved
          // template's stylesheet into the isolated canvas clone as well.
          onclone: cloned => {
            doc.head.querySelectorAll('style').forEach(style =>
              cloned.head.append(style.cloneNode(true)));
          },
        },
        jsPDF: { unit: 'mm', format: 'a4', orientation: 'portrait' },
        pagebreak: { mode: ['css', 'legacy'], avoid: ['tr', 'header', 'footer'] },
      }).from(doc.body).outputPdf('arraybuffer');
      return new Uint8Array(buffer);
    } finally {
      frame.remove();
    }
  };

  // Browsers only allow a new tab during the click itself. The tab opens
  // right away and is sent to the WhatsApp chat once the document is ready.
  let pending = null;
  window.gymproWhatsAppOpen = () => {
    try { pending?.close(); } catch (_) {}
    pending = window.open('', '_blank');
    if (!pending) return false;
    try {
      pending.document.title = 'Opening WhatsApp…';
      pending.document.body.innerHTML =
        '<style>@keyframes s{to{transform:rotate(360deg)}}</style>' +
        '<div style="font:16px system-ui,Arial,sans-serif;color:#08152f;display:flex;flex-direction:column;align-items:center;justify-content:center;gap:16px;height:90vh">' +
        '<div style="width:36px;height:36px;border:4px solid #d7efe0;border-top-color:#25d366;border-radius:50%;animation:s .9s linear infinite"></div>' +
        '<div>Preparing the WhatsApp chat…</div></div>';
    } catch (_) {}
    return true;
  };
  window.gymproWhatsAppGo = url => {
    const target = pending; pending = null;
    if (target && !target.closed) {
      try { target.opener = null; } catch (_) {}
      target.location.replace(url);
      return true;
    }
    return !!window.open(url, '_blank', 'noopener');
  };
  window.gymproWhatsAppCancel = () => {
    try { pending?.close(); } catch (_) {}
    pending = null;
  };
})();
