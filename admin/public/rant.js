/* The rant tabs: write first, then leave an email and/or a phone number,
   then the quiz button. The page sets <body data-tab="...">. */
(function(){
  var SUPABASE_URL = "https://sxwhldbjizzeesexsurh.supabase.co";
  var ANON_KEY = "eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJpc3MiOiJzdXBhYmFzZSIsInJlZiI6InN4d2hsZGJqaXp6ZWVzZXhzdXJoIiwicm9sZSI6ImFub24iLCJpYXQiOjE3ODE2NTQzOTEsImV4cCI6MjA5NzIzMDM5MX0.gNrKElxIqDFQGE1_NIH2YJb5xtZaPebDJHXFoCk-jt4";
  var tab = document.body.getAttribute("data-tab");
  var $ = function(id){ return document.getElementById(id); };
  var rantId = null;

  function rpc(name, body){
    return fetch(SUPABASE_URL + "/rest/v1/rpc/" + name, {
      method:"POST", keepalive:true,
      headers:{ "Content-Type":"application/json", "apikey":ANON_KEY, "Authorization":"Bearer " + ANON_KEY },
      body: JSON.stringify(body)
    }).then(function(r){ return r.json().catch(function(){ return null; }).then(function(j){ if (!r.ok) throw new Error((j && j.message) || "Something broke."); return j; }); });
  }
  function show(id){ ["s-rant","s-thanks","s-done"].forEach(function(s){ $(s).classList.toggle("on", s === id); }); window.scrollTo(0,0); }

  $("take").addEventListener("input", function(){ $("send").disabled = $("take").value.trim() === ""; });

  $("rantform").onsubmit = function(e){
    e.preventDefault();
    var body = $("take").value.trim(); if (!body) return;
    var btn = $("send"); btn.disabled = true; btn.innerHTML = '<span class="spin"></span>One sec';
    rpc("submit_rant", { p: { tab: tab, body: body, user_agent: navigator.userAgent, website: $("website").value } })
      .then(function(id){ rantId = id; })
      .catch(function(){ rantId = null; })   // still thank them; the take is what they came to say
      .then(function(){ show("s-thanks"); });
  };

  var emailOk = function(v){ return /^[^@\s]+@[^@\s]+\.[^@\s]+$/.test(v.trim()); };
  var phoneOk = function(v){ return v.replace(/\D/g, "").length >= 7; };
  function ready(){
    var e = $("email").value.trim(), p = $("phone").value.trim();
    // Either one is enough; whatever is filled in has to be real.
    return (e !== "" || p !== "") && (e === "" || emailOk(e)) && (p === "" || phoneOk(p));
  }
  ["email","phone"].forEach(function(id){
    $(id).addEventListener("input", function(){ $("sendmail").disabled = !ready(); });
  });
  $("mailform").onsubmit = function(e){
    e.preventDefault();
    if (!ready()) return;
    var btn = $("sendmail"); btn.disabled = true;
    var done = function(){ show("s-done"); };
    if (!rantId) { done(); return; }
    rpc("attach_rant_contact", { p_id: rantId, p_email: $("email").value.trim() || null, p_phone: $("phone").value.trim() || null })
      .then(done).catch(function(err){
        $("mailerr").textContent = String(err && err.message || "Something broke."); btn.disabled = false;
      });
  };
})();
