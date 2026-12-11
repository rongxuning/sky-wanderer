package sport

import (
	"context"
	"crypto/rand"
	"fmt"
	"regexp"
	"time"

	"skywanderer/codes/service/user"
)

var sportName = regexp.MustCompile(`^[A-Za-z][A-Za-z0-9]{0,31}$`)

type API struct {
	accounts *user.Service
	store    Store
	now      func() time.Time
	newID    func() string
}

func NewAPI(accounts *user.Service, store Store) *API {
	return &API{
		accounts: accounts,
		store:    store,
		now:      time.Now,
		newID:    newID,
	}
}

type person struct {
	UserID      string              `json:"userId"`
	UID         string              `json:"uid"`
	DisplayName string              `json:"displayName"`
	Email       string              `json:"email,omitempty"`
	PhoneMask   string              `json:"phoneMask"`
	Avatar      *user.AvatarPayload `json:"avatar"`
}

type requestCard struct {
	RequestID   string              `json:"requestId"`
	UserID      string              `json:"userId"`
	UID         string              `json:"uid"`
	DisplayName string              `json:"displayName"`
	Email       string              `json:"email,omitempty"`
	PhoneMask   string              `json:"phoneMask"`
	Avatar      *user.AvatarPayload `json:"avatar"`
	CreatedAt   string              `json:"createdAt"`
}

type friendList struct {
	UID      string        `json:"uid"`
	Friends  []person      `json:"friends"`
	Incoming []requestCard `json:"incoming"`
	Outgoing []requestCard `json:"outgoing"`
}

type memberView struct {
	UserID       string `json:"userId"`
	DisplayName  string `json:"displayName"`
	Role         string `json:"role"`
	InviteStatus string `json:"inviteStatus"`
	WorkoutState string `json:"workoutState"`
}

type roomView struct {
	ID         string       `json:"id"`
	Sport      string       `json:"sport"`
	RouteName  string       `json:"routeName"`
	HostUserID string       `json:"hostUserId"`
	Route      []Point      `json:"route"`
	Members    []memberView `json:"members"`
	CreatedAt  string       `json:"createdAt"`
	ExpiresAt  string       `json:"expiresAt"`
}

type inviteView struct {
	SessionID  string `json:"sessionId"`
	HostUserID string `json:"hostUserId"`
	HostName   string `json:"hostName"`
	Sport      string `json:"sport"`
	RouteName  string `json:"routeName"`
	CreatedAt  string `json:"createdAt"`
}

type inbox struct {
	Invites []inviteView `json:"invites"`
	Current *roomView    `json:"current"`
}

type peerView struct {
	UserID       string   `json:"userId"`
	DisplayName  string   `json:"displayName"`
	State        string   `json:"state"`
	Latitude     float64  `json:"latitude"`
	Longitude    float64  `json:"longitude"`
	PaceSecPerKm *float64 `json:"paceSecPerKm"`
	HeartRate    *float64 `json:"heartRate"`
	Cadence      *float64 `json:"cadence"`
	UpdatedAt    string   `json:"updatedAt"`
	Stale        bool     `json:"stale"`
}

type presenceResult struct {
	Peers []peerView `json:"peers"`
}

type CreateInput struct {
	Sport     string
	RouteName string
	Route     []Point
	FriendIDs []string
}

type PresenceInput struct {
	State        string
	Latitude     float64
	Longitude    float64
	PaceSecPerKm *float64
	HeartRate    *float64
	Cadence      *float64
}

func (a *API) RequestFriend(ctx context.Context, token, uid string) (requestCard, error) {
	me, err := a.accounts.CurrentUser(ctx, token)
	if err != nil {
		return requestCard{}, err
	}
	card, err := a.accounts.AccountByUID(ctx, uid)
	if err != nil {
		return requestCard{}, err
	}
	if card.ID == me.ID {
		return requestCard{}, errCode("self_request", "you cannot add yourself")
	}
	var view requestCard
	err = a.store.InTx(ctx, func(tx Store) error {
		if friends, err := a.areFriends(ctx, tx, me.ID, card.ID); err != nil {
			return err
		} else if friends {
			return errCode("already_friends", "you are already friends")
		}
		rows, err := tx.RequestsTouching(ctx, me.ID)
		if err != nil {
			return err
		}
		for _, row := range rows {
			if row.Status != "pending" {
				continue
			}
			if row.From == me.ID && row.To == card.ID {
				view = requestCardFrom(row, card)
				return nil
			}
			if row.From == card.ID && row.To == me.ID {
				return errCode("incoming_pending", "this person already sent you a request")
			}
		}
		row := Request{
			ID:        a.newID(),
			From:      me.ID,
			To:        card.ID,
			Status:    "pending",
			CreatedAt: a.now(),
		}
		if err := tx.InsertRequest(ctx, row); err != nil {
			return err
		}
		view = requestCardFrom(row, card)
		return nil
	})
	return view, err
}

func (a *API) AcceptFriend(ctx context.Context, token, requestID string) error {
	me, err := a.accounts.CurrentUser(ctx, token)
	if err != nil {
		return err
	}
	return a.store.InTx(ctx, func(tx Store) error {
		row, err := tx.FindRequest(ctx, requestID)
		if err != nil {
			return err
		}
		if row == nil {
			return errCode("not_found", "friend request was not found")
		}
		if row.To != me.ID {
			return errCode("forbidden", "only the recipient can accept this request")
		}
		if row.Status == "accepted" {
			return nil
		}
		if row.Status != "pending" {
			return errCode("not_found", "friend request was not found")
		}
		row.Status = "accepted"
		if err := tx.UpdateRequest(ctx, *row); err != nil {
			return err
		}
		left, right := orderedPair(row.From, row.To)
		return tx.InsertFriendship(ctx, Friendship{UserA: left, UserB: right, CreatedAt: a.now()})
	})
}

func (a *API) DeclineFriend(ctx context.Context, token, requestID string) error {
	me, err := a.accounts.CurrentUser(ctx, token)
	if err != nil {
		return err
	}
	return a.store.InTx(ctx, func(tx Store) error {
		row, err := tx.FindRequest(ctx, requestID)
		if err != nil {
			return err
		}
		if row == nil {
			return errCode("not_found", "friend request was not found")
		}
		if row.To != me.ID && row.From != me.ID {
			return errCode("forbidden", "this request belongs to someone else")
		}
		if row.Status != "pending" {
			return nil
		}
		row.Status = "declined"
		return tx.UpdateRequest(ctx, *row)
	})
}

func (a *API) DeleteFriend(ctx context.Context, token, otherID string) error {
	me, err := a.accounts.CurrentUser(ctx, token)
	if err != nil {
		return err
	}
	return a.store.InTx(ctx, func(tx Store) error {
		friends, err := a.areFriends(ctx, tx, me.ID, otherID)
		if err != nil {
			return err
		}
		if !friends {
			return errCode("not_found", "friend was not found")
		}
		left, right := orderedPair(me.ID, otherID)
		return tx.DeleteFriendship(ctx, left, right)
	})
}

func (a *API) ListFriends(ctx context.Context, token string) (friendList, error) {
	me, err := a.accounts.CurrentUser(ctx, token)
	if err != nil {
		return friendList{}, err
	}
	var list friendList
	err = a.store.InTx(ctx, func(tx Store) error {
		ships, err := tx.FriendshipsOf(ctx, me.ID)
		if err != nil {
			return err
		}
		requests, err := tx.RequestsTouching(ctx, me.ID)
		if err != nil {
			return err
		}
		ids := map[string]struct{}{}
		for _, row := range ships {
			ids[otherOf(row, me.ID)] = struct{}{}
		}
		for _, row := range requests {
			if row.Status != "pending" {
				continue
			}
			if row.From == me.ID {
				ids[row.To] = struct{}{}
			}
			if row.To == me.ID {
				ids[row.From] = struct{}{}
			}
		}
		cards, err := a.accounts.AccountCards(ctx, keys(ids))
		if err != nil {
			return err
		}
		list.Friends = []person{}
		for _, row := range ships {
			list.Friends = append(list.Friends, personFrom(cards[otherOf(row, me.ID)]))
		}
		list.Incoming = []requestCard{}
		list.Outgoing = []requestCard{}
		for _, row := range requests {
			if row.Status != "pending" {
				continue
			}
			if row.To == me.ID {
				list.Incoming = append(list.Incoming, requestCardFrom(row, cards[row.From]))
			}
			if row.From == me.ID {
				list.Outgoing = append(list.Outgoing, requestCardFrom(row, cards[row.To]))
			}
		}
		return nil
	})
	list.UID = me.UID
	return list, err
}

func (a *API) CreateSession(ctx context.Context, token string, input CreateInput) (roomView, error) {
	me, err := a.accounts.CurrentUser(ctx, token)
	if err != nil {
		return roomView{}, err
	}
	if !sportName.MatchString(input.Sport) {
		return roomView{}, errCode("invalid_sport", "sport is invalid")
	}
	if len(input.Route) > maxRoutePoints {
		return roomView{}, errCode("route_too_large", "route snapshot is too large")
	}
	for _, point := range input.Route {
		if !validPoint(point) {
			return roomView{}, errCode("invalid_coordinate", "route coordinate is invalid")
		}
	}
	friendIDs := uniqueIDs(input.FriendIDs)
	if len(friendIDs) == 0 {
		return roomView{}, errCode("invite_required", "choose at least one friend")
	}
	if len(friendIDs)+1 > maxMembers {
		return roomView{}, errCode("too_many_members", "a session can include at most 8 people")
	}
	for _, id := range friendIDs {
		if id == me.ID {
			return roomView{}, errCode("invalid_member", "you cannot invite yourself")
		}
	}
	var created Session
	err = a.store.InTx(ctx, func(tx Store) error {
		if busy, err := a.occupying(ctx, tx, me.ID); err != nil {
			return err
		} else if busy {
			return errCode("session_busy", "finish or decline your current session first")
		}
		for _, id := range friendIDs {
			friends, err := a.areFriends(ctx, tx, me.ID, id)
			if err != nil {
				return err
			}
			if !friends {
				return errCode("not_friend", "you can only invite friends")
			}
			if busy, err := a.occupying(ctx, tx, id); err != nil {
				return err
			} else if busy {
				return errCode("member_busy", "that friend is already in a session")
			}
		}
		now := a.now()
		route := input.Route
		if len(route) == 0 {
			route = nil
		}
		created = Session{
			ID:         a.newID(),
			HostUserID: me.ID,
			Sport:      input.Sport,
			RouteName:  input.RouteName,
			Route:      route,
			Status:     "open",
			CreatedAt:  now,
			ExpiresAt:  now.Add(sessionLife),
		}
		if err := tx.InsertSession(ctx, created); err != nil {
			return err
		}
		if err := tx.InsertMember(ctx, Member{
			SessionID:    created.ID,
			UserID:       me.ID,
			Role:         "host",
			InviteStatus: "joined",
			UseHostRoute: route != nil,
			WorkoutState: "not_started",
		}); err != nil {
			return err
		}
		for _, id := range friendIDs {
			if err := tx.InsertMember(ctx, Member{
				SessionID:    created.ID,
				UserID:       id,
				Role:         "guest",
				InviteStatus: "invited",
				WorkoutState: "not_started",
			}); err != nil {
				return err
			}
		}
		return nil
	})
	if err != nil {
		return roomView{}, err
	}
	return a.room(ctx, a.store, created, true)
}

func (a *API) ReviseSession(ctx context.Context, token, sessionID string, input CreateInput, replaceRoute bool) (roomView, error) {
	me, err := a.accounts.CurrentUser(ctx, token)
	if err != nil {
		return roomView{}, err
	}
	friendIDs := uniqueIDs(input.FriendIDs)
	if len(friendIDs) == 0 {
		return roomView{}, errCode("invite_required", "choose at least one friend")
	}
	if len(friendIDs)+1 > maxMembers {
		return roomView{}, errCode("too_many_members", "a session can include at most 8 people")
	}
	for _, id := range friendIDs {
		if id == me.ID {
			return roomView{}, errCode("invalid_member", "you cannot invite yourself")
		}
	}
	if replaceRoute {
		if !sportName.MatchString(input.Sport) {
			return roomView{}, errCode("invalid_sport", "sport is invalid")
		}
		if len(input.Route) > maxRoutePoints {
			return roomView{}, errCode("route_too_large", "route snapshot is too large")
		}
		for _, point := range input.Route {
			if !validPoint(point) {
				return roomView{}, errCode("invalid_coordinate", "route coordinate is invalid")
			}
		}
	}
	var updated Session
	err = a.store.InTx(ctx, func(tx Store) error {
		session, member, err := a.memberOf(ctx, tx, sessionID, me.ID)
		if err != nil {
			return err
		}
		if member.Role != "host" {
			return errCode("forbidden", "only the host can change this session")
		}
		if member.WorkoutState != "not_started" {
			return errCode("invite_locked", "the invitation cannot change after someone joins")
		}
		members, err := tx.Members(ctx, session.ID)
		if err != nil {
			return err
		}
		for _, row := range members {
			if row.Role == "guest" && row.InviteStatus == "joined" {
				return errCode("invite_locked", "the invitation cannot change after someone joins")
			}
		}
		selected := map[string]struct{}{}
		for _, id := range friendIDs {
			selected[id] = struct{}{}
			friends, err := a.areFriends(ctx, tx, me.ID, id)
			if err != nil {
				return err
			}
			if !friends {
				return errCode("not_friend", "you can only invite friends")
			}
			busy, err := a.occupyingOther(ctx, tx, id, session.ID)
			if err != nil {
				return err
			}
			if busy {
				return errCode("member_busy", "that friend is already in a session")
			}
		}
		existing := map[string]Member{}
		for _, row := range members {
			if row.Role == "guest" {
				existing[row.UserID] = row
			}
		}
		for id := range selected {
			row, ok := existing[id]
			if !ok {
				if err := tx.InsertMember(ctx, Member{
					SessionID:    session.ID,
					UserID:       id,
					Role:         "guest",
					InviteStatus: "invited",
					WorkoutState: "not_started",
				}); err != nil {
					return err
				}
				continue
			}
			if row.InviteStatus == "declined" || row.WorkoutState == "finished" {
				row.InviteStatus = "invited"
				row.WorkoutState = "not_started"
				row.UseHostRoute = false
				if err := tx.UpdateMember(ctx, row); err != nil {
					return err
				}
			}
		}
		for id, row := range existing {
			if _, keep := selected[id]; keep {
				continue
			}
			if row.InviteStatus == "declined" && row.WorkoutState == "finished" {
				continue
			}
			row.InviteStatus = "declined"
			row.WorkoutState = "finished"
			if err := tx.UpdateMember(ctx, row); err != nil {
				return err
			}
			if err := tx.DeletePresence(ctx, session.ID, id); err != nil {
				return err
			}
		}
		if replaceRoute {
			route := input.Route
			if len(route) == 0 {
				route = nil
			}
			session.Sport = input.Sport
			session.RouteName = input.RouteName
			session.Route = route
			if err := tx.UpdateSession(ctx, *session); err != nil {
				return err
			}
			member.UseHostRoute = route != nil
			if err := tx.UpdateMember(ctx, *member); err != nil {
				return err
			}
		}
		updated = *session
		return nil
	})
	if err != nil {
		return roomView{}, err
	}
	return a.room(ctx, a.store, updated, true)
}

func (a *API) Inbox(ctx context.Context, token string) (inbox, error) {
	me, err := a.accounts.CurrentUser(ctx, token)
	if err != nil {
		return inbox{}, err
	}
	box := inbox{Invites: []inviteView{}}
	err = a.store.InTx(ctx, func(tx Store) error {
		memberships, err := tx.Memberships(ctx, me.ID)
		if err != nil {
			return err
		}
		for _, member := range memberships {
			session, err := a.openSession(ctx, tx, member.SessionID)
			if err != nil || session == nil {
				if err != nil {
					return err
				}
				continue
			}
			if member.InviteStatus == "invited" {
				host, err := a.accounts.AccountCards(ctx, []string{session.HostUserID})
				if err != nil {
					return err
				}
				name := host[session.HostUserID].DisplayName
				box.Invites = append(box.Invites, inviteView{
					SessionID:  session.ID,
					HostUserID: session.HostUserID,
					HostName:   name,
					Sport:      session.Sport,
					RouteName:  session.RouteName,
					CreatedAt:  user.FormatTime(session.CreatedAt),
				})
				continue
			}
			if member.InviteStatus == "joined" && member.WorkoutState != "finished" {
				showRoute := member.Role == "host" || member.UseHostRoute
				view, err := a.room(ctx, tx, *session, showRoute)
				if err != nil {
					return err
				}
				box.Current = &view
			}
		}
		return nil
	})
	return box, err
}

func (a *API) Join(ctx context.Context, token, sessionID string, acceptRoute bool) (roomView, error) {
	me, err := a.accounts.CurrentUser(ctx, token)
	if err != nil {
		return roomView{}, err
	}
	var view roomView
	err = a.store.InTx(ctx, func(tx Store) error {
		session, member, err := a.memberOf(ctx, tx, sessionID, me.ID)
		if err != nil {
			return err
		}
		if member.Role == "host" {
			show := session.Route != nil
			view, err = a.room(ctx, tx, *session, show)
			return err
		}
		if member.InviteStatus == "declined" || member.WorkoutState == "finished" {
			return errCode("forbidden", "this invite is no longer open")
		}
		if member.InviteStatus != "joined" {
			if busy, err := a.occupyingOther(ctx, tx, me.ID, sessionID); err != nil {
				return err
			} else if busy {
				return errCode("session_busy", "finish or decline your current session first")
			}
		}
		if member.WorkoutState == "not_started" {
			member.InviteStatus = "joined"
			member.UseHostRoute = acceptRoute && len(session.Route) > 0
			if err := tx.UpdateMember(ctx, *member); err != nil {
				return err
			}
		}
		view, err = a.room(ctx, tx, *session, member.UseHostRoute)
		return err
	})
	return view, err
}

func (a *API) DeclineSession(ctx context.Context, token, sessionID string) error {
	me, err := a.accounts.CurrentUser(ctx, token)
	if err != nil {
		return err
	}
	return a.store.InTx(ctx, func(tx Store) error {
		session, member, err := a.memberOf(ctx, tx, sessionID, me.ID)
		if err != nil {
			return err
		}
		if member.Role == "host" {
			return errCode("forbidden", "the host finishes their own workout")
		}
		if member.WorkoutState == "running" || member.WorkoutState == "paused" {
			return errCode("already_started", "finish the workout instead of declining")
		}
		member.InviteStatus = "declined"
		member.WorkoutState = "finished"
		if err := tx.UpdateMember(ctx, *member); err != nil {
			return err
		}
		if err := tx.DeletePresence(ctx, session.ID, me.ID); err != nil {
			return err
		}
		return a.closeIfSettled(ctx, tx, session)
	})
}

func (a *API) Finish(ctx context.Context, token, sessionID string) error {
	me, err := a.accounts.CurrentUser(ctx, token)
	if err != nil {
		return err
	}
	return a.store.InTx(ctx, func(tx Store) error {
		session, member, err := a.memberOf(ctx, tx, sessionID, me.ID)
		if err != nil {
			return err
		}
		if member.InviteStatus != "joined" {
			return errCode("forbidden", "join the session before finishing")
		}
		member.WorkoutState = "finished"
		if err := tx.UpdateMember(ctx, *member); err != nil {
			return err
		}
		if err := tx.DeletePresence(ctx, session.ID, me.ID); err != nil {
			return err
		}
		return a.closeIfSettled(ctx, tx, session)
	})
}

func (a *API) Publish(ctx context.Context, token, sessionID string, input PresenceInput) (presenceResult, error) {
	me, err := a.accounts.CurrentUser(ctx, token)
	if err != nil {
		return presenceResult{}, err
	}
	if input.State != "running" && input.State != "paused" {
		return presenceResult{}, errCode("invalid_state", "state must be running or paused")
	}
	if !validPoint(Point{Latitude: input.Latitude, Longitude: input.Longitude}) {
		return presenceResult{}, errCode("invalid_coordinate", "coordinate is invalid")
	}
	if !optionalMetric(input.PaceSecPerKm) || !optionalMetric(input.HeartRate) || !optionalMetric(input.Cadence) {
		return presenceResult{}, errCode("invalid_metric", "pace, heart rate, and cadence must be finite")
	}
	var result presenceResult
	err = a.store.InTx(ctx, func(tx Store) error {
		session, member, err := a.memberOf(ctx, tx, sessionID, me.ID)
		if err != nil {
			return err
		}
		if member.InviteStatus != "joined" || member.WorkoutState == "finished" {
			return errCode("forbidden", "this workout is not sharing a location")
		}
		now := a.now()
		if err := tx.UpsertPresence(ctx, Presence{
			SessionID:    session.ID,
			UserID:       me.ID,
			State:        input.State,
			Latitude:     input.Latitude,
			Longitude:    input.Longitude,
			PaceSecPerKm: blankMetric(input.PaceSecPerKm),
			HeartRate:    blankMetric(input.HeartRate),
			Cadence:      blankMetric(input.Cadence),
			UpdatedAt:    now,
		}); err != nil {
			return err
		}
		member.WorkoutState = input.State
		if err := tx.UpdateMember(ctx, *member); err != nil {
			return err
		}
		rows, err := tx.Presence(ctx, session.ID)
		if err != nil {
			return err
		}
		ids := []string{}
		for _, row := range rows {
			if row.UserID != me.ID {
				ids = append(ids, row.UserID)
			}
		}
		cards, err := a.accounts.AccountCards(ctx, ids)
		if err != nil {
			return err
		}
		members, err := tx.Members(ctx, session.ID)
		if err != nil {
			return err
		}
		visible := map[string]Member{}
		for _, item := range members {
			visible[item.UserID] = item
		}
		result.Peers = []peerView{}
		for _, row := range rows {
			if row.UserID == me.ID {
				continue
			}
			item, ok := visible[row.UserID]
			if !ok || item.InviteStatus != "joined" {
				continue
			}
			if item.WorkoutState != "running" && item.WorkoutState != "paused" {
				continue
			}
			result.Peers = append(result.Peers, peerView{
				UserID:       row.UserID,
				DisplayName:  cards[row.UserID].DisplayName,
				State:        row.State,
				Latitude:     row.Latitude,
				Longitude:    row.Longitude,
				PaceSecPerKm: row.PaceSecPerKm,
				HeartRate:    row.HeartRate,
				Cadence:      row.Cadence,
				UpdatedAt:    user.FormatTime(row.UpdatedAt),
				Stale:        now.Sub(row.UpdatedAt) > staleAfter,
			})
		}
		return nil
	})
	return result, err
}

func (a *API) areFriends(ctx context.Context, tx Store, left, right string) (bool, error) {
	rows, err := tx.FriendshipsOf(ctx, left)
	if err != nil {
		return false, err
	}
	userA, userB := orderedPair(left, right)
	for _, row := range rows {
		if row.UserA == userA && row.UserB == userB {
			return true, nil
		}
	}
	return false, nil
}

func (a *API) occupying(ctx context.Context, tx Store, userID string) (bool, error) {
	return a.occupyingOther(ctx, tx, userID, "")
}

func (a *API) occupyingOther(ctx context.Context, tx Store, userID, exceptSession string) (bool, error) {
	rows, err := tx.Memberships(ctx, userID)
	if err != nil {
		return false, err
	}
	for _, member := range rows {
		if member.SessionID == exceptSession {
			continue
		}
		session, err := a.openSession(ctx, tx, member.SessionID)
		if err != nil || session == nil {
			if err != nil {
				return false, err
			}
			continue
		}
		if memberOccupies(member) {
			return true, nil
		}
	}
	return false, nil
}

func memberOccupies(member Member) bool {
	if member.InviteStatus == "declined" {
		return false
	}
	if member.InviteStatus == "invited" {
		return true
	}
	return member.InviteStatus == "joined" && member.WorkoutState != "finished"
}

func (a *API) openSession(ctx context.Context, tx Store, id string) (*Session, error) {
	session, err := tx.FindSession(ctx, id)
	if err != nil || session == nil {
		return session, err
	}
	if session.Status != "open" || !a.now().Before(session.ExpiresAt) {
		if session.Status == "open" {
			session.Status = "closed"
			if err := tx.UpdateSession(ctx, *session); err != nil {
				return nil, err
			}
		}
		return nil, nil
	}
	return session, nil
}

func (a *API) memberOf(ctx context.Context, tx Store, sessionID, userID string) (*Session, *Member, error) {
	session, err := a.openSession(ctx, tx, sessionID)
	if err != nil {
		return nil, nil, err
	}
	if session == nil {
		stored, err := tx.FindSession(ctx, sessionID)
		if err != nil {
			return nil, nil, err
		}
		if stored == nil {
			return nil, nil, errCode("not_found", "live session was not found")
		}
		return nil, nil, errCode("session_closed", "this session has ended")
	}
	members, err := tx.Members(ctx, sessionID)
	if err != nil {
		return nil, nil, err
	}
	for i := range members {
		if members[i].UserID == userID {
			return session, &members[i], nil
		}
	}
	return nil, nil, errCode("forbidden", "you are not in this session")
}

func (a *API) closeIfSettled(ctx context.Context, tx Store, session *Session) error {
	members, err := tx.Members(ctx, session.ID)
	if err != nil {
		return err
	}
	for _, member := range members {
		if member.InviteStatus == "invited" {
			return nil
		}
		if member.InviteStatus == "joined" && member.WorkoutState != "finished" {
			return nil
		}
	}
	session.Status = "closed"
	return tx.UpdateSession(ctx, *session)
}

func (a *API) room(ctx context.Context, tx Store, session Session, includeRoute bool) (roomView, error) {
	members, err := tx.Members(ctx, session.ID)
	if err != nil {
		return roomView{}, err
	}
	ids := make([]string, 0, len(members))
	for _, member := range members {
		ids = append(ids, member.UserID)
	}
	cards, err := a.accounts.AccountCards(ctx, ids)
	if err != nil {
		return roomView{}, err
	}
	view := roomView{
		ID:         session.ID,
		Sport:      session.Sport,
		RouteName:  session.RouteName,
		HostUserID: session.HostUserID,
		Members:    []memberView{},
		CreatedAt:  user.FormatTime(session.CreatedAt),
		ExpiresAt:  user.FormatTime(session.ExpiresAt),
	}
	if includeRoute {
		view.Route = session.Route
	}
	if view.Route == nil {
		view.Route = []Point{}
	}
	for _, member := range members {
		view.Members = append(view.Members, memberView{
			UserID:       member.UserID,
			DisplayName:  cards[member.UserID].DisplayName,
			Role:         member.Role,
			InviteStatus: member.InviteStatus,
			WorkoutState: member.WorkoutState,
		})
	}
	return view, nil
}

func requestCardFrom(row Request, card user.AccountCard) requestCard {
	other := row.To
	if card.ID != "" {
		other = card.ID
	}
	return requestCard{
		RequestID:   row.ID,
		UserID:      other,
		UID:         card.UID,
		DisplayName: card.DisplayName,
		Email:       card.Email,
		PhoneMask:   maskPhone(card.Phone),
		Avatar:      card.Avatar,
		CreatedAt:   user.FormatTime(row.CreatedAt),
	}
}

func personFrom(card user.AccountCard) person {
	return person{
		UserID:      card.ID,
		UID:         card.UID,
		DisplayName: card.DisplayName,
		Email:       card.Email,
		PhoneMask:   maskPhone(card.Phone),
		Avatar:      card.Avatar,
	}
}

func otherOf(row Friendship, self string) string {
	if row.UserA == self {
		return row.UserB
	}
	return row.UserA
}

func keys(ids map[string]struct{}) []string {
	out := make([]string, 0, len(ids))
	for id := range ids {
		out = append(out, id)
	}
	return out
}

func uniqueIDs(ids []string) []string {
	seen := map[string]struct{}{}
	var out []string
	for _, id := range ids {
		if id == "" {
			continue
		}
		if _, ok := seen[id]; ok {
			continue
		}
		seen[id] = struct{}{}
		out = append(out, id)
	}
	return out
}

func validPoint(point Point) bool {
	return point.Latitude >= -90 && point.Latitude <= 90 && point.Longitude >= -180 && point.Longitude <= 180
}

func optionalMetric(value *float64) bool {
	if value == nil {
		return true
	}
	return !(*value < 0) && *value == *value && *value <= 100000
}

func blankMetric(value *float64) *float64 {
	if value == nil || *value == 0 {
		return nil
	}
	return value
}

func maskPhone(canonical string) string {
	digits := canonical
	if len(digits) > 0 && digits[0] == '+' {
		digits = digits[1:]
	}
	if len(canonical) >= 3 && canonical[:3] == "+86" && len(digits) == 13 {
		local := digits[2:]
		return local[:3] + "****" + local[7:]
	}
	if len(digits) <= 4 {
		return digits
	}
	return digits[:3] + "****" + digits[len(digits)-2:]
}

func newID() string {
	var raw [16]byte
	if _, err := rand.Read(raw[:]); err != nil {
		return fmt.Sprintf("id-%d", time.Now().UnixNano())
	}
	raw[6] = (raw[6] & 0x0f) | 0x40
	raw[8] = (raw[8] & 0x3f) | 0x80
	return fmt.Sprintf("%x-%x-%x-%x-%x", raw[0:4], raw[4:6], raw[6:8], raw[8:10], raw[10:])
}
