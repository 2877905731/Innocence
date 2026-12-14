package com.innocence.server.modules.plan.service;

import com.fasterxml.jackson.databind.ObjectMapper;
import com.innocence.server.common.exception.BusinessException;
import com.innocence.server.common.exception.ErrorCode;
import com.innocence.server.common.web.*;
import com.innocence.server.modules.account.domain.UserSession;
import com.innocence.server.modules.account.service.SessionAuthService;
import com.innocence.server.modules.plan.controller.StudyPlanController;
import com.innocence.server.modules.plan.dto.request.SaveTodayPlanRequest;
import org.junit.jupiter.api.*;
import org.springframework.beans.factory.annotation.Autowired;
import org.springframework.boot.test.context.SpringBootTest;
import org.springframework.boot.test.mock.mockito.MockBean;
import org.springframework.jdbc.core.JdbcTemplate;
import org.springframework.transaction.annotation.Transactional;
import org.springframework.test.web.servlet.MockMvc;
import org.springframework.test.web.servlet.setup.MockMvcBuilders;
import org.springframework.test.web.servlet.request.MockHttpServletRequestBuilder;

import java.util.*;
import java.time.LocalDate;
import static org.junit.jupiter.api.Assertions.*;
import static org.mockito.Mockito.*;
import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.put;
import static org.springframework.test.web.servlet.result.MockMvcResultMatchers.*;

@SpringBootTest(properties = "logging.level.com.innocence.server=INFO")
@Transactional
class CompletionHttpIntegrationTest {
    @Autowired StudyPlanService plans;
    @Autowired JdbcTemplate db;
    @Autowired ObjectMapper json;
    @MockBean SessionAuthService auth;
    MockMvc mvc;
    Long user, a, b;
    long base;
    LocalDate date = LocalDate.of(2027, 2, 3);

    @BeforeEach void setup() throws Exception {
        String name = UUID.randomUUID().toString().replace("-", "");
        db.update("INSERT INTO app_user(user_no,nickname) VALUES(?,?)", name, "fixture");
        user = db.queryForObject("SELECT id FROM app_user WHERE user_no=?", Long.class, name);
        UserSession session = new UserSession();
        session.setUserId(user);
        when(auth.requireActiveSession("windows", "fixture")).thenReturn(session);
        mvc = MockMvcBuilders.standaloneSetup(new StudyPlanController(plans))
                .addInterceptors(new AuthInterceptor(auth)).setControllerAdvice(new GlobalExceptionHandler()).build();
        var plan = plans.saveTodayPlan(user, json.readValue("""
                {"planDate":"2027-02-03","items":[{"title":"a","startSlot":10,"endSlot":12,"actualMinutes":7},
                  {"title":"b","plannedMinutes":30}]}
                """, SaveTodayPlanRequest.class));
        base = plan.getDayRevision();
        a = plan.getItems().get(0).getId();
        b = plan.getItems().get(1).getId();
    }

    @AfterEach void clear() { RequestUserContext.clear(); }

    Map<String,Object> change(long id, boolean target) {
        return new HashMap<>(Map.of("operationId", UUID.randomUUID().toString(), "clientEntityId", Long.toString(id),
                "clientTime", "2026-12-13T01:00:00Z", "clientVersion", 1, "planDate", date.toString(),
                "baseRevision", base, "completed", target));
    }

    MockHttpServletRequestBuilder call(long id, Map<String,Object> body) throws Exception {
        return put("/api/app/v1/plans/today/items/{id}/completion",id)
                .header("Authorization","Bearer fixture").header("X-Device-Type","windows")
                .contentType("application/json").content(json.writeValueAsString(body));
    }

    void expect(long id, Map<String,Object> change, String outcome, long revision) throws Exception {
        mvc.perform(call(id,change)).andExpect(status().isOk())
                .andExpect(jsonPath("$.data.operationId").value(change.get("operationId")))
                .andExpect(jsonPath("$.data.outcome").value(outcome))
                .andExpect(jsonPath("$.data.plan.dayRevision").value((int)revision));
    }

    @Test void batchesRespectOwnerYearEmptyParentsAndStableOrder() {
        db.update("INSERT INTO weekly_plan_template(user_id,template_name) VALUES(?,'only')", user);
        Long template = db.queryForObject("SELECT id FROM weekly_plan_template WHERE user_id=?", Long.class, user);
        db.update("""
                INSERT INTO weekly_plan_template_item(template_id,user_id,title,sort_order)
                VALUES(?,?,'last',2),(?,?,'first',1),(?,?,'second',1),(?,?,'foreign',0)
                """, template,user, template,user, template,user, template,user + 1);
        var items = plans.getDayTemplates(user).get(0).getItems();
        assertEquals(List.of("first","second","last"), items.stream().map(item -> item.getTitle()).toList());
        db.update("""
                INSERT INTO annual_plan_segment(user_id,client_entity_id,plan_year,title,start_month,end_month,sort_order)
                VALUES(?,'a',2027,'empty',1,1,0),(?,'b',2027,'current',2,3,1),(?,'c',2028,'next',1,2,2)
                """, user, user, user);
        Long segment = db.queryForObject(
                "SELECT id FROM annual_plan_segment WHERE user_id=? AND client_entity_id='b'", Long.class, user);
        db.update("""
                INSERT INTO annual_plan_segment_subtask(segment_id,user_id,title,sort_order)
                VALUES(?,?,'second',2),(?,?,'first',1),(?,?,'foreign',0)
                """, segment,user, segment,user, segment,user + 1);
        var segments = plans.getAnnualPlanOverview(user, 2027).segments();
        assertEquals(2, segments.size());
        assertTrue(segments.get(0).subtasks().isEmpty());
        assertEquals(List.of("first","second"),
                segments.get(1).subtasks().stream().map(task -> task.title()).toList());
    }

    @Test void replaysNeverUndoNewerChangesOrRecreateItems() throws Exception {
        var first = change(a,true);
        expect(a,first,"applied",base+1);
        expect(a,first,"applied",base+1);
        expect(a,change(a,true),"unchanged",base+1);
        expect(b,change(b,true),"applied",base+2);
        var next = change(a,false);
        next.put("previousOperationId",first.get("operationId"));
        expect(a,next,"applied",base+3);
        expect(a,first,"applied",base+3);
        var result = plans.getTodayPlan(user,date);
        assertEquals(1,result.getCompletedCount());
        assertEquals(a,result.getItems().get(0).getId());
        assertEquals(0,result.getItems().get(0).getCompleted());
        assertEquals(7,result.getItems().get(0).getActualMinutes());
        assertEquals(10,result.getItems().get(0).getStartSlot());
        assertEquals(b,result.getItems().get(1).getId());
        assertEquals(1,result.getItems().get(1).getCompleted());
    }

    @Test void staleEditorCannotOverwriteANewerCompletion() throws Exception {
        var edit = json.readValue("""
                {"planDate":"2027-02-03","items":[{"title":"new","plannedMinutes":15}]}
                """, SaveTodayPlanRequest.class);
        edit.setBaseRevision(base);
        expect(a,change(a,true),"applied",base+1);
        var error = assertThrows(BusinessException.class, () -> plans.saveTodayPlan(user,edit));
        assertEquals(4101, error.getCode());
        assertEquals(1, plans.getTodayPlan(user,date).getCompletedCount());
        edit.setBaseRevision(base+1);
        assertEquals(base+2, plans.saveTodayPlan(user,edit).getDayRevision());
    }

    @Test void staleOrUnrelatedPredecessorsCannotOverride() throws Exception {
        var first = change(a,true);
        expect(a,first,"applied",base+1);
        expect(a,change(a,false),"conflict",base+1);
        var wrong = change(b,true);
        wrong.put("previousOperationId",first.get("operationId"));
        expect(b,wrong,"conflict",base+1);
        var future = change(b,true);
        future.put("baseRevision",base+8);
        expect(b,future,"conflict",base+1);
        assertEquals(1,plans.getTodayPlan(user,date).getCompletedCount());
    }

    @Test void rejectsUnauthenticatedAndForbiddenRequestsWithoutWriting() throws Exception {
        mvc.perform(put("/api/app/v1/plans/today/items/{id}/completion", a)
                        .contentType("application/json").content(json.writeValueAsBytes(change(a,true))))
                .andExpect(status().isUnauthorized()).andExpect(jsonPath("$.code").value(2000));
        when(auth.requireActiveSession("windows", "fixture"))
                .thenThrow(new BusinessException(ErrorCode.FORBIDDEN, "操作被拒绝"));
        mvc.perform(call(a,change(a,true))).andExpect(status().isForbidden())
                .andExpect(jsonPath("$.code").value(2001));
        assertEquals(base, plans.getTodayPlan(user,date).getDayRevision());
        assertEquals(0, plans.getTodayPlan(user,date).getCompletedCount());
    }

    @Test void anotherAccountCannotReplayAnOperationOrModifyTheOriginalTask() throws Exception {
        var first = change(a,true);
        expect(a,first,"applied",base+1);
        String name = UUID.randomUUID().toString().replace("-", "");
        db.update("INSERT INTO app_user(user_no,nickname) VALUES(?,?)", name, "second");
        UserSession other = new UserSession();
        other.setUserId(db.queryForObject("SELECT id FROM app_user WHERE user_no=?", Long.class, name));
        when(auth.requireActiveSession("windows", "fixture")).thenReturn(other);
        mvc.perform(call(a,first)).andExpect(status().isNotFound())
                .andExpect(jsonPath("$.code").value(4004));
        mvc.perform(call(a,change(a,false))).andExpect(status().isNotFound())
                .andExpect(jsonPath("$.code").value(4004));
        assertEquals(base+1, plans.getTodayPlan(user,date).getDayRevision());
        assertEquals(1, plans.getTodayPlan(user,date).getCompletedCount());
    }

    @Test void rejectsMissingFieldsForeignIdsAndReusedKeys() throws Exception {
        var request = change(a,true);
        request.remove("completed");
        mvc.perform(call(a,request)).andExpect(status().isBadRequest());
        mvc.perform(call(Long.MAX_VALUE,change(Long.MAX_VALUE,true))).andExpect(status().isNotFound());
        mvc.perform(call(b,change(a,true))).andExpect(status().isBadRequest());
        var first = change(a,true);
        expect(a,first,"applied",base+1);
        first.put("completed",false);
        mvc.perform(call(a,first)).andExpect(status().isBadRequest());
        assertEquals(base+1,plans.getTodayPlan(user,date).getDayRevision());
    }
}
